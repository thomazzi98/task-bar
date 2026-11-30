@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import TaskBarCore
import VideoToolbox

/// The file a recording is written to: one H.264 or HEVC video track and, when anything is
/// recorded, one AAC audio track.
///
/// It is a QuickTime movie written in fragments, not an MP4, because the writer only fragments
/// the movie type. Measured, with the file copied four seconds into a recording and opened: the
/// MP4 type with the fragment option set played the first two seconds (one index for the first
/// interval, the rest unindexed) and ended as a plain `ftyp mdat moov`; an MP4 with no option was
/// unplayable; the movie type played all four. A fragmented movie can be opened as far as the
/// last fragment, a second or two before the moment the writer died. Closed cleanly, the writer
/// folds the fragments into one index at the end (`ftyp wide mdat moov`), so an unfinished
/// recording is either layout, and recovery knows both. `ScreenRecorderFinisher` turns it into the
/// MP4 that is shared once the recording ends.
///
/// Not thread-safe: the recorder uses it from one queue. `finish` is the one call that may be
/// made from elsewhere once that queue has gone quiet.
@available(macOS 15.0, *)
final class ScreenRecorderWriter: @unchecked Sendable {
    /// How far a crash can reach back. Short enough to lose little, long enough that the fragments
    /// are not a cost: a fragment is one `moof` of about a kilobyte.
    static let fragmentInterval = CMTime(seconds: 1, preferredTimescale: 1)
    static let audioBitrate = 128_000
    /// How far above the average budget any one second may go.
    static let peakFactor = 1.5

    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private var hasStartedSession = false

    init(
        url: URL, size: RecordingPixelSize, framesPerSecond: Int, codec: ScreenRecordingOptions.Codec, bitsPerSecond: Int,
        keyframeSeconds: Double, keyframeFrames: Int, withAudio: Bool
    ) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieFragmentInterval = Self.fragmentInterval

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitsPerSecond,
            AVVideoExpectedSourceFrameRateKey: framesPerSecond,
            // A keyframe is where a viewer can jump to, and on a screen full of text it costs more
            // than all the pictures between two of them. So a screen that does not move goes long
            // between them, and the cap in frames keeps one every few seconds under motion, where
            // the encoder would otherwise stretch the interval for nothing (`RecordingKeyframeRule`).
            // B-frames reorder timestamps for a gain a mostly still screen does not need.
            AVVideoMaxKeyFrameIntervalDurationKey: keyframeSeconds,
            AVVideoMaxKeyFrameIntervalKey: keyframeFrames,
            AVVideoAllowFrameReorderingKey: false,
            // The average is a target the hardware encoder overshoots on hard motion (measured at
            // twice the budget on particles flying everywhere), so a ceiling over any second
            // goes with it.
            kVTCompressionPropertyKey_DataRateLimits as String: [
                Int(Double(bitsPerSecond) * Self.peakFactor / 8), 1
            ]
        ]
        let codecType: AVVideoCodecType
        switch codec {
        case .h264:
            codecType = .h264
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        case .hevc:
            codecType = .hevc
        }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codecType,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
            // What the capture is configured to deliver, so the file says so and nothing converts.
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            // Hardware when the Mac has it, the software encoder when it does not.
            AVVideoEncoderSpecificationKey: [
                kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true
            ],
            AVVideoCompressionPropertiesKey: compression
        ])
        video.expectsMediaDataInRealTime = true
        writer.add(video)

        if withAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: AudioMixer.sampleRate,
                AVNumberOfChannelsKey: AudioMixer.channelCount,
                AVEncoderBitRateKey: Self.audioBitrate
            ])
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            audio = input
        } else {
            audio = nil
        }
        guard writer.startWriting() else { throw writer.error ?? RecorderWriterError.couldNotStart }
    }

    var hasAudio: Bool { audio != nil }

    /// Where the file's timeline begins: the first picture's timestamp.
    func startSession(at time: CMTime) {
        guard !hasStartedSession else { return }
        hasStartedSession = true
        writer.startSession(atSourceTime: time)
    }

    var failure: Error? { writer.status == .failed ? (writer.error ?? RecorderWriterError.failed) : nil }

    /// False when the encoder is behind: the caller drops the picture, because waiting would
    /// stall the capture and everything behind it.
    var canAcceptVideo: Bool { video.isReadyForMoreMediaData }
    var canAcceptAudio: Bool { audio?.isReadyForMoreMediaData ?? false }

    @discardableResult
    func appendVideo(_ buffer: CMSampleBuffer) -> Bool { video.append(buffer) }

    @discardableResult
    func appendAudio(_ buffer: CMSampleBuffer) -> Bool { audio?.append(buffer) ?? false }

    /// Ends the file at `endTime`: the pictures hold their last frame until then, so a screen that
    /// stopped changing a minute ago still makes a file that is as long as the recording.
    func finish(endingAt endTime: CMTime?) async -> Error? {
        guard hasStartedSession else {
            writer.cancelWriting()
            return RecorderWriterError.nothingWritten
        }
        video.markAsFinished()
        audio?.markAsFinished()
        if let endTime { writer.endSession(atSourceTime: endTime) }
        await writer.finishWriting()
        return writer.status == .completed ? nil : (writer.error ?? RecorderWriterError.failed)
    }

    /// Gives up: removes what was written.
    func cancel() {
        writer.cancelWriting()
    }
}

enum RecorderWriterError: LocalizedError {
    case couldNotStart
    case failed
    case nothingWritten

    var errorDescription: String? {
        switch self {
        case .couldNotStart: "The recording file could not be started."
        case .failed: "The recording file could not be written."
        case .nothingWritten: "No picture was captured."
        }
    }
}
