@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import TaskBarCore

/// What a finished video file is, read back from the file by code: tracks, durations, layout, and
/// whether every frame decodes. Nothing here produces a picture for anyone to look at.
struct MovieFacts: Sendable {
    struct Track: Sendable {
        var kind: String
        var codec: String
        var width: Int?
        var height: Int?
        var framesPerSecond: Float?
        var sampleRate: Double?
        var channels: Int?
        var seconds: TimeInterval
        var bitsPerSecond: Double
        /// Colour tags on a video track, as the file declares them.
        var colour: String?
    }

    var bytes: Int64
    var layout: MovieLayout
    var isPlayable: Bool
    var seconds: TimeInterval
    var tracks: [Track]
}

/// What decoding every picture of the file found.
struct VideoScan: Sendable {
    var framesDecoded = 0
    /// How many pictures the track holds, counted without decoding.
    var framesInTrack = 0
    var firstTime: TimeInterval = 0
    var lastTime: TimeInterval = 0
    var longestGap: TimeInterval = 0
    var error: String?
    /// Presentation times at which the corner patch turned white.
    var flashes: [TimeInterval] = []
    /// The part of the first and of the last picture that is not black, as fractions of the
    /// picture: what is left of a frame when the content does not fill it.
    var firstContent: CGRect?
    var lastContent: CGRect?
}

/// What reading the whole audio track found.
struct AudioScan: Sendable {
    var frames = 0
    var sampleRate: Double = 0
    var peak: Float = 0
    var firstTime: TimeInterval = 0
    var error: String?
    /// Times at which a click began.
    var clicks: [TimeInterval] = []

    var seconds: TimeInterval { sampleRate > 0 ? Double(frames) / sampleRate : 0 }
}

enum MovieAnalysis {
    static func facts(of url: URL) async throws -> MovieFacts {
        let asset = AVURLAsset(url: url)
        let layout = try MovieAtoms.layout(of: url)
        let playable = (try? await asset.load(.isPlayable)) ?? false
        let seconds = (try? await asset.load(.duration).seconds) ?? 0
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)??.int64Value ?? 0

        var tracks: [MovieFacts.Track] = []
        for track in (try? await asset.load(.tracks)) ?? [] {
            let descriptions = (try? await track.load(.formatDescriptions)) ?? []
            let description = descriptions.first
            let subtype = description.map { fourCharacterCode(CMFormatDescriptionGetMediaSubType($0)) } ?? "?"
            let duration = (try? await track.load(.timeRange).duration.seconds) ?? 0
            let rate = Double((try? await track.load(.estimatedDataRate)) ?? 0)
            var entry = MovieFacts.Track(
                kind: track.mediaType == .video ? "video" : track.mediaType == .audio ? "audio" : track.mediaType.rawValue,
                codec: subtype, seconds: duration, bitsPerSecond: rate
            )
            if track.mediaType == .video {
                let dimensions = (try? await track.load(.naturalSize)) ?? .zero
                entry.width = Int(dimensions.width)
                entry.height = Int(dimensions.height)
                entry.framesPerSecond = try? await track.load(.nominalFrameRate)
                entry.colour = description.map(colourTags)
            } else if track.mediaType == .audio, let description,
                      let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
                entry.sampleRate = basic.mSampleRate
                entry.channels = Int(basic.mChannelsPerFrame)
            }
            tracks.append(entry)
        }
        return MovieFacts(bytes: size, layout: layout, isPlayable: playable, seconds: seconds, tracks: tracks)
    }

    private static func fourCharacterCode(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xFF) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func colourTags(_ description: CMFormatDescription) -> String {
        func tag(_ key: CFString) -> String {
            (CMFormatDescriptionGetExtension(description, extensionKey: key) as? String) ?? "none"
        }
        return "primaries \(tag(kCMFormatDescriptionExtension_ColorPrimaries)), transfer \(tag(kCMFormatDescriptionExtension_TransferFunction)), matrix \(tag(kCMFormatDescriptionExtension_YCbCrMatrix))"
    }

    // MARK: Pictures

    /// Decodes every picture of the first video track. With `patch`, also finds when that part of
    /// the picture (fractions of the frame, origin top-left) turns white.
    static func scanVideo(of url: URL, patch: CGRect?, measuresContent: Bool = false) async -> VideoScan {
        var scan = VideoScan()
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
            scan.error = "no video track"
            return scan
        }
        do {
            let reader = try AVAssetReader(asset: asset)
            // The decoder's own layout, so that nothing converts: the luma plane is read as it is.
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ])
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else {
                scan.error = reader.error?.localizedDescription ?? "the reader did not start"
                return scan
            }
            var previous: TimeInterval?
            var wasOn = false
            while let buffer = output.copyNextSampleBuffer() {
                let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                if scan.framesDecoded == 0 { scan.firstTime = time }
                scan.lastTime = time
                if let previous { scan.longestGap = max(scan.longestGap, time - previous) }
                previous = time
                scan.framesDecoded += 1
                if let patch, let image = CMSampleBufferGetImageBuffer(buffer) {
                    let on = meanLuma(of: image, in: patch) > 128
                    if on, !wasOn { scan.flashes.append(time) }
                    wasOn = on
                }
                if measuresContent, let image = CMSampleBufferGetImageBuffer(buffer) {
                    let content = contentBounds(of: image)
                    if scan.framesDecoded == 1 { scan.firstContent = content }
                    scan.lastContent = content
                }
            }
            if reader.status == .failed { scan.error = reader.error?.localizedDescription ?? "the reader failed" }
        } catch {
            scan.error = error.localizedDescription
        }

        // The track's own count of pictures, to compare with what decoded.
        if let passthrough = try? AVAssetReader(asset: asset) {
            let raw = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            passthrough.add(raw)
            if passthrough.startReading() {
                // A buffer read without decoding can hold several pictures.
                while let buffer = raw.copyNextSampleBuffer() { scan.framesInTrack += CMSampleBufferGetNumSamples(buffer) }
            }
        }
        return scan
    }

    /// The box around everything brighter than black, sampled sparsely.
    private static func contentBounds(of image: CVPixelBuffer) -> CGRect? {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(image, 0)
        let height = CVPixelBufferGetHeightOfPlane(image, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in Swift.stride(from: 0, to: height, by: 4) {
            for x in Swift.stride(from: 0, to: width, by: 4) where bytes[y * stride + x] > 24 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(
            x: Double(minX) / Double(width), y: Double(minY) / Double(height),
            width: Double(maxX - minX + 1) / Double(width), height: Double(maxY - minY + 1) / Double(height)
        )
    }

    private static func meanLuma(of image: CVPixelBuffer, in patch: CGRect) -> Double {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return 0 }
        let width = CVPixelBufferGetWidthOfPlane(image, 0)
        let height = CVPixelBufferGetHeightOfPlane(image, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let x0 = max(Int(patch.minX * Double(width)) + 2, 0)
        let x1 = min(Int(patch.maxX * Double(width)) - 2, width)
        let y0 = max(Int(patch.minY * Double(height)) + 2, 0)
        let y1 = min(Int(patch.maxY * Double(height)) - 2, height)
        guard x1 > x0, y1 > y0 else { return 0 }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var total = 0
        var count = 0
        for y in Swift.stride(from: y0, to: y1, by: 3) {
            for x in Swift.stride(from: x0, to: x1, by: 3) {
                total += Int(bytes[y * stride + x])
                count += 1
            }
        }
        return count > 0 ? Double(total) / Double(count) : 0
    }

    // MARK: Sound

    /// Reads the whole audio track as 48 kHz stereo `Float`, and finds where a click begins: the
    /// first sample above `threshold`, then nothing is taken for `deadTime`. A click is heard twice
    /// when the microphone is on, once as the Mac plays it and a moment later in the room, and the
    /// second belongs to the first.
    static func scanAudio(of url: URL, threshold: Float = 0.01, deadTime: TimeInterval = 0.15) async -> AudioScan {
        var scan = AudioScan()
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else {
            scan.error = "no audio track"
            return scan
        }
        do {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: AudioMixer.sampleRate,
                AVNumberOfChannelsKey: AudioMixer.channelCount,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false,
                AVLinearPCMIsBigEndianKey: false
            ])
            reader.add(output)
            guard reader.startReading() else {
                scan.error = reader.error?.localizedDescription ?? "the reader did not start"
                return scan
            }
            scan.sampleRate = Double(AudioMixer.sampleRate)
            let rate = Double(AudioMixer.sampleRate)
            var deadUntil = -Double.infinity
            var isFirst = true
            while let buffer = output.copyNextSampleBuffer() {
                let start = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                if isFirst {
                    scan.firstTime = start
                    isFirst = false
                }
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                var length = 0
                var pointer: UnsafeMutablePointer<Int8>?
                guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr,
                      let pointer
                else { continue }
                let frames = length / (MemoryLayout<Float>.size * AudioMixer.channelCount)
                let samples = UnsafeBufferPointer(start: UnsafeRawPointer(pointer).assumingMemoryBound(to: Float.self), count: frames * AudioMixer.channelCount)
                for frame in 0..<frames {
                    let level = max(abs(samples[frame * 2]), abs(samples[frame * 2 + 1]))
                    scan.peak = max(scan.peak, level)
                    let time = start + Double(frame) / rate
                    if level > threshold, time >= deadUntil {
                        scan.clicks.append(time)
                        deadUntil = time + deadTime
                    }
                }
                scan.frames += frames
            }
            if reader.status == .failed { scan.error = reader.error?.localizedDescription ?? "the reader failed" }
        } catch {
            scan.error = error.localizedDescription
        }
        return scan
    }

    // MARK: Sync

    /// How far each click is from the flash it belongs to, in seconds: positive when the sound
    /// comes after the picture.
    struct SyncReport: Sendable {
        var offsets: [(flash: TimeInterval, offset: TimeInterval)]
        var flashes: Int
        var clicks: Int

        /// Mean of the first and last few, which is what is compared: one pair is too noisy, the
        /// quantisation of a picture to the frame it appears in alone is a frame.
        func mean(first count: Int) -> TimeInterval? { Self.mean(offsets.prefix(count).map(\.offset)) }
        func mean(last count: Int) -> TimeInterval? { Self.mean(offsets.suffix(count).map(\.offset)) }
        var mean: TimeInterval? { Self.mean(offsets.map(\.offset)) }

        /// Milliseconds per minute the sound moves against the picture, by least squares.
        var driftMillisecondsPerMinute: Double? {
            guard offsets.count >= 3 else { return nil }
            let xs = offsets.map(\.flash)
            let ys = offsets.map(\.offset)
            let meanX = xs.reduce(0, +) / Double(xs.count)
            let meanY = ys.reduce(0, +) / Double(ys.count)
            let numerator = zip(xs, ys).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) }
            let denominator = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
            guard denominator > 0 else { return nil }
            return numerator / denominator * 60 * 1000
        }

        private static func mean(_ values: [TimeInterval]) -> TimeInterval? {
            values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
    }

    /// Pairs every flash with the nearest click within 0.2 s of it.
    static func pair(flashes: [TimeInterval], clicks: [TimeInterval]) -> SyncReport {
        var offsets: [(flash: TimeInterval, offset: TimeInterval)] = []
        for flash in flashes {
            guard let nearest = clicks.min(by: { abs($0 - flash) < abs($1 - flash) }), abs(nearest - flash) < 0.2 else { continue }
            offsets.append((flash, nearest - flash))
        }
        return SyncReport(offsets: offsets, flashes: flashes.count, clicks: clicks.count)
    }
}
