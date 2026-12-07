@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import TaskBarCore

/// Turns the audio buffers ScreenCaptureKit delivers, whatever their format, into the interleaved
/// stereo 48 kHz `Float` samples `AudioMixer` takes.
///
/// The Mac's audio arrives as 48 kHz planar stereo and the microphone as whatever the device gives
/// (mono at 48 kHz on the built-in one, 16 kHz when a Bluetooth headset is in call mode). A buffer
/// that is already 48 kHz `Float`, mono or stereo, is only laid out again; anything else goes
/// through `AVAudioConverter`, which costs several times as much for the hundred buffers a second
/// the microphone sends. The device can change in the middle of a recording, so the format is read
/// from every buffer and the converter is rebuilt when it differs from the last. One instance per
/// source: a converter keeps the tail of the previous buffer and must never see two streams.
///
/// Not thread-safe; the recorder calls it from its one queue.
final class MixFormatConverter {
    /// Nil only if the system refused a fixed, valid description; every conversion then fails.
    static let target = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Double(AudioMixer.sampleRate),
        channels: AVAudioChannelCount(AudioMixer.channelCount), interleaved: true
    )

    /// What identifies a format for the purpose of noticing that it changed.
    private struct Signature: Equatable {
        var sampleRate: Double
        var channels: UInt32
        var flags: UInt32
        var bits: UInt32
        var formatID: UInt32

        init(_ description: AudioStreamBasicDescription) {
            sampleRate = description.mSampleRate
            channels = description.mChannelsPerFrame
            flags = description.mFormatFlags
            bits = description.mBitsPerChannel
            formatID = description.mFormatID
        }

        /// 48 kHz, 32-bit float, one or two channels: laid out directly.
        var isDirect: Bool {
            formatID == kAudioFormatLinearPCM && flags & kAudioFormatFlagIsFloat != 0 && bits == 32
                && sampleRate == Double(AudioMixer.sampleRate) && (1...2).contains(channels)
        }
    }

    private var converter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?
    private var lastSignature: Signature?
    /// How many times the source's format changed after the first buffer.
    private(set) var formatChanges = 0
    /// The sample rate of the last buffer, or 0 before the first.
    var lastSampleRate: Double { lastSignature?.sampleRate ?? 0 }

    /// Forgets what a rate converter holds of the buffers before. Called when the recording goes on
    /// after a pause: its tail belongs to sound from minutes ago and would be mixed into the first
    /// milliseconds of the new. The next buffer rebuilds the converter; format changes are still counted.
    func reset() {
        converter = nil
        sourceFormat = nil
    }

    /// Seconds of audio in `buffer`, at its own sample rate.
    static func seconds(of buffer: CMSampleBuffer) -> TimeInterval {
        let duration = CMSampleBufferGetDuration(buffer).seconds
        return duration.isFinite ? duration : 0
    }

    func samples(from buffer: CMSampleBuffer) -> [Float]? {
        guard let description = CMSampleBufferGetFormatDescription(buffer),
              let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee
        else { return nil }
        let signature = Signature(basic)
        noteFormat(signature)
        if signature.isDirect { return Self.layOut(buffer, signature: signature) }

        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let frames = CMSampleBufferGetNumSamples(buffer)
        guard frames > 0, let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else {
            return nil
        }
        input.frameLength = AVAudioFrameCount(frames)
        let copied = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            buffer, at: 0, frameCount: Int32(frames), into: input.mutableAudioBufferList
        )
        guard copied == noErr else { return nil }
        return convert(input)
    }

    /// The same for a buffer made by hand, which is what the self-test of a format change drives.
    func samples(from input: AVAudioPCMBuffer) -> [Float]? {
        let signature = Signature(input.format.streamDescription.pointee)
        noteFormat(signature)
        if signature.isDirect, let data = input.floatChannelData {
            let frames = Int(input.frameLength)
            let channels = Int(signature.channels)
            let planes = input.format.isInterleaved ? [UnsafePointer(data[0])] : (0..<channels).map { UnsafePointer(data[$0]) }
            return Self.interleave(frames: frames, channels: channels, isInterleaved: input.format.isInterleaved, planes: planes)
        }
        return convert(input)
    }

    private func noteFormat(_ signature: Signature) {
        if let lastSignature, lastSignature != signature { formatChanges += 1 }
        lastSignature = signature
    }

    // MARK: Direct

    /// Reads the sample buffer's audio in place and lays it out as the mixer wants it.
    private static func layOut(_ buffer: CMSampleBuffer, signature: Signature) -> [Float]? {
        let channels = Int(signature.channels)
        let isInterleaved = signature.flags & kAudioFormatFlagIsNonInterleaved == 0
        let list = AudioBufferList.allocate(maximumBuffers: isInterleaved ? 1 : channels)
        defer { free(list.unsafeMutablePointer) }
        var block: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            buffer, bufferListSizeNeededOut: nil, bufferListOut: list.unsafeMutablePointer,
            bufferListSize: AudioBufferList.sizeInBytes(maximumBuffers: list.count),
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block
        )
        guard status == noErr, list.count == (isInterleaved ? 1 : channels) else { return nil }
        var planes: [UnsafePointer<Float>] = []
        var frames = Int.max
        for audio in list {
            guard let data = audio.mData else { return nil }
            planes.append(UnsafePointer(data.assumingMemoryBound(to: Float.self)))
            frames = min(frames, Int(audio.mDataByteSize) / (MemoryLayout<Float>.size * (isInterleaved ? channels : 1)))
        }
        guard frames > 0, frames != Int.max else { return nil }
        // `block` keeps the samples alive until here.
        return withExtendedLifetime(block) {
            interleave(frames: frames, channels: channels, isInterleaved: isInterleaved, planes: planes)
        }
    }

    /// One or two channels, interleaved or one plane each, as interleaved stereo.
    private static func interleave(frames: Int, channels: Int, isInterleaved: Bool, planes: [UnsafePointer<Float>]) -> [Float] {
        let width = AudioMixer.channelCount
        return [Float](unsafeUninitializedCapacity: frames * width) { output, count in
            count = frames * width
            guard let first = planes.first else {
                output.update(repeating: 0)
                return
            }
            if channels == 1 {
                for frame in 0..<frames {
                    output[frame * 2] = first[frame]
                    output[frame * 2 + 1] = first[frame]
                }
            } else if isInterleaved {
                output.baseAddress?.update(from: first, count: frames * width)
            } else {
                let right = planes.count > 1 ? planes[1] : first
                for frame in 0..<frames {
                    output[frame * 2] = first[frame]
                    output[frame * 2 + 1] = right[frame]
                }
            }
        }
    }

    // MARK: Conversion

    private func convert(_ input: AVAudioPCMBuffer) -> [Float]? {
        guard let target = Self.target else { return nil }
        let format = input.format
        if converter == nil || sourceFormat != format {
            converter = AVAudioConverter(from: format, to: target)
            sourceFormat = format
        }
        guard let converter else { return nil }
        let ratio = target.sampleRate / format.sampleRate
        let capacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded(.up)) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        let source = OneBuffer(input)
        var failure: NSError?
        let status = converter.convert(to: converted, error: &failure) { _, inputStatus in
            // The converter asks for input until it has enough: this one buffer, once.
            guard let next = source.take() else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            inputStatus.pointee = .haveData
            return next
        }
        guard status != .error, failure == nil else { return nil }

        let count = Int(converted.frameLength) * AudioMixer.channelCount
        guard count > 0, let data = converted.floatChannelData else { return nil }
        // The target is interleaved, so channel 0 holds every channel's samples in turn.
        return Array(UnsafeBufferPointer(start: data[0], count: count))
    }
}

/// Hands a buffer to the converter's input callback once. The callback is formed in a context the
/// compiler treats as concurrent, so the "already given" state lives in an object.
private final class OneBuffer: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }

    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}

/// Packs mixed samples into the sample buffers the writer's AAC input takes.
enum MixedAudioBuffers {
    private static let description: CMAudioFormatDescription? = {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Double(AudioMixer.sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(MemoryLayout<Float>.size * AudioMixer.channelCount),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(MemoryLayout<Float>.size * AudioMixer.channelCount),
            mChannelsPerFrame: UInt32(AudioMixer.channelCount),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var description: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &description
        )
        return description
    }()

    /// `samples` is interleaved stereo; its first frame is at `time` on the capture clock.
    static func make(samples: [Float], at time: CMTime) -> CMSampleBuffer? {
        let frames = samples.count / AudioMixer.channelCount
        guard frames > 0, let description else { return nil }
        let bytes = frames * AudioMixer.channelCount * MemoryLayout<Float>.size

        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        ) == noErr, let block else { return nil }
        let filled = samples.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes
            )
        }
        guard filled == noErr else { return nil }

        var buffer: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: description, sampleCount: frames,
            presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &buffer
        ) == noErr else { return nil }
        return buffer
    }
}
