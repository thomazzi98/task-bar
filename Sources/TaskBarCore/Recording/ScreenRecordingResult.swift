import Foundation

/// Why a recording ended. Every one of them leaves what was recorded saved.
public enum ScreenRecordingEndReason: Equatable, Sendable {
    /// The person stopped it.
    case stoppedByPerson
    /// The person stopped it from macOS's own screen-recording control in the menu bar. A normal
    /// stop, not a failure.
    case stoppedFromSystem
    case windowClosed
    case displayDisconnected
    /// The disk ran down to the floor `RecordingDiskGuard` keeps.
    case diskNearlyFull
    /// ScreenCaptureKit reported an error. The text is the system's own, for the developer; the
    /// sentence a person reads does not repeat it.
    case captureFailed(String)
    /// The file could not be written any longer, whatever the reason was.
    case writeFailed(String)

    /// Nothing went wrong: the person ended it, here or in macOS.
    public var isNormal: Bool {
        switch self {
        case .stoppedByPerson, .stoppedFromSystem: true
        case .windowClosed, .displayDisconnected, .diskNearlyFull, .captureFailed, .writeFailed: false
        }
    }

    /// What the person is told. The ones that ended it by themselves say that what was recorded is
    /// saved, which is the first thing anyone wants to know.
    public var sentence: String {
        switch self {
        case .stoppedByPerson: "Recording stopped."
        case .stoppedFromSystem: "Recording stopped from the macOS menu bar."
        case .windowClosed: "The window was closed, so the recording ended. What was recorded is saved."
        case .displayDisconnected: "The display was disconnected, so the recording ended. What was recorded is saved."
        case .diskNearlyFull: "The disk is almost full, so the recording ended. What was recorded is saved."
        case .captureFailed: "The screen could not be captured any longer, so the recording ended. What was recorded is saved."
        case .writeFailed: "The recording could not be written to the disk any longer, so it ended. What reached the disk is saved."
        }
    }

    /// ScreenCaptureKit's `SCStreamError` codes that mean something to a person. The numbers are
    /// the header's, kept here so the rule can be tested without the framework.
    public enum StreamErrorCode {
        public static let userDeclined = -3801
        public static let noWindowList = -3813
        public static let noDisplayList = -3814
        public static let noCaptureSource = -3815
        public static let userStopped = -3817
    }

    /// What an error that ended a stream means, given what was being recorded. The window of a
    /// recording that is closed, and the display of one that is unplugged, both leave a stream with
    /// nothing to capture; which of them it was is known from the target.
    public static func fromStreamError(code: Int, message: String, target: CaptureTarget) -> ScreenRecordingEndReason {
        switch code {
        case StreamErrorCode.userStopped:
            return .stoppedFromSystem
        case StreamErrorCode.noWindowList, StreamErrorCode.noDisplayList, StreamErrorCode.noCaptureSource:
            switch target {
            case .window: return .windowClosed
            case .display, .region: return .displayDisconnected
            }
        default:
            return .captureFailed(message)
        }
    }
}

/// Why a recording could not start.
public enum ScreenRecordingFailure: LocalizedError, Equatable, Sendable {
    case notPermitted
    /// The display or window chosen is no longer there.
    case targetGone(CaptureTarget)
    /// The folder is missing or cannot be written.
    case destinationNotWritable
    /// Not enough room to start: see `RecordingDiskGuard`.
    case diskTooFull
    case alreadyRecording
    case captureFailed(String)

    public var errorDescription: String? { sentence }

    /// For the person. Honest about what is needed, and says nothing that cannot be guaranteed.
    public var sentence: String {
        switch self {
        case .notPermitted:
            "Screen Recording is off for TaskBar. Turn it on in System Settings > Privacy & Security, then reopen TaskBar."
        case .targetGone(let target):
            switch target {
            case .window: "That window is gone, so there is nothing to record."
            case .display, .region: "That display is not available any more, so there is nothing to record."
            }
        case .destinationNotWritable:
            "The recording could not be saved there. Check that the folder exists and that TaskBar can write to it."
        case .diskTooFull:
            "There is not enough free space on the disk to start a recording."
        case .alreadyRecording:
            "A recording is already running."
        case .captureFailed:
            "The screen could not be captured."
        }
    }
}

/// What happened to an audio source during a recording.
public enum RecordedAudio: Equatable, Sendable {
    case notRequested
    case recorded
    /// Asked for, but macOS does not let TaskBar use it. The recording went on without it.
    case notAllowed
    /// Asked for and allowed, but no audio ever arrived: no input device, say.
    case nothingArrived

    public var wasRecorded: Bool { self == .recorded }
}

/// The counts behind one recording, for the developer commands and for finding out why a file is
/// not what it should be.
public struct ScreenRecordingStatistics: Equatable, Sendable {
    /// Pictures written to the file.
    public var framesWritten = 0
    /// Pictures ScreenCaptureKit delivered that were not complete (it also reports "idle" and
    /// "blank" frames, which carry nothing to write).
    public var framesSkipped = 0
    /// The `SCFrameStatus` values those frames had, each once, in the order they were first seen:
    /// what ScreenCaptureKit said instead of a picture.
    public var skippedStatuses: [Int] = []
    /// Complete pictures that could not be written: the encoder was behind, or the timestamp did
    /// not move forward.
    public var framesDropped = 0
    public var systemAudioSeconds: TimeInterval = 0
    public var systemAudioPeak: Float = 0
    public var microphoneSeconds: TimeInterval = 0
    public var microphonePeak: Float = 0
    /// The loudest sample of the mixed track.
    public var mixedPeak: Float = 0
    /// Audio frames that arrived for a time already written, and were dropped.
    public var lateAudioFrames = 0
    /// Buffers of audio that did not follow the previous one: gaps in a source.
    public var audioJumps = 0
    /// Seconds the mixed track spans.
    public var mixedSeconds: TimeInterval = 0
    /// The longest an audio buffer took to reach the recorder after it was captured. The mixed
    /// track is written this far behind the clock, so it is also what the latency has to cover.
    public var maximumAudioDelay: TimeInterval = 0

    public init() {}
}

/// What a finished recording is.
public struct ScreenRecordingResult: Equatable, Sendable {
    /// The saved file, or nil when nothing could be saved: the recording ended before the first
    /// picture arrived.
    public var file: URL?
    public var duration: TimeInterval
    public var bytes: Int64
    public var size: RecordingPixelSize
    public var systemAudio: RecordedAudio
    public var microphone: RecordedAudio
    public var reason: ScreenRecordingEndReason
    public var statistics: ScreenRecordingStatistics
    /// The file is a QuickTime movie because the step that turns it into an MP4 failed. It plays in
    /// QuickTime and in most players, and is whole.
    public var isMovieInsteadOfMP4: Bool

    public init(
        file: URL?,
        duration: TimeInterval,
        bytes: Int64,
        size: RecordingPixelSize,
        systemAudio: RecordedAudio,
        microphone: RecordedAudio,
        reason: ScreenRecordingEndReason,
        statistics: ScreenRecordingStatistics = ScreenRecordingStatistics(),
        isMovieInsteadOfMP4: Bool = false
    ) {
        self.file = file
        self.duration = duration
        self.bytes = bytes
        self.size = size
        self.systemAudio = systemAudio
        self.microphone = microphone
        self.reason = reason
        self.statistics = statistics
        self.isMovieInsteadOfMP4 = isMovieInsteadOfMP4
    }
}

/// Free space on the disk a recording is written to: the floor below which it stops.
public enum RecordingDiskGuard {
    public static let gigabyte: Int64 = 1_000_000_000

    /// What must be free after the recording is saved, for the person's own use of the Mac.
    public static let reserve: Int64 = gigabyte
    /// Room to start with: the reserve and a few minutes of recording.
    public static let minimumToStart: Int64 = 2 * gigabyte

    /// Whether a recording may start with `available` bytes free.
    public static func canStart(availableBytes: Int64) -> Bool {
        availableBytes >= minimumToStart
    }

    /// Whether a recording of `recordedBytes` so far must stop with `availableBytes` free. The floor
    /// rises with the file because turning the movie into an MP4 writes a second copy of it before
    /// the first is removed: stopping at the reserve alone would leave nothing for that.
    public static func mustStop(availableBytes: Int64, recordedBytes: Int64, reserve: Int64 = RecordingDiskGuard.reserve) -> Bool {
        availableBytes < reserve + max(recordedBytes, 0)
    }
}
