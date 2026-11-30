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
    /// A stop was asked while the recording was still starting. Nothing was left recording and no
    /// file was kept: the person who asked to stop did not want one.
    case cancelled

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
        case .cancelled:
            "The recording was stopped before it started, so nothing was recorded."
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
    /// Audio arrived, but most of it was dropped before it reached the track (it came too late to
    /// be placed), so the file holds little or none of it.
    case mostlyLost

    public var wasRecorded: Bool { self == .recorded }

    /// What a source did, judged by what reached the track and not by what was delivered: a source
    /// whose buffers all arrive too late is delivering plenty and recording nothing.
    ///
    /// Audio captured before the track began does not count either way, because the track starts at
    /// the first picture. More than half of the rest dropped is "mostly lost": the first few
    /// buffers of a source may be late while the clocks settle, and that is not worth a warning.
    public static func outcome(requested: Bool, allowed: Bool, counters: AudioMixer.SourceCounters) -> RecordedAudio {
        guard requested else { return .notRequested }
        guard allowed else { return .notAllowed }
        let eligible = counters.framesReceived - counters.framesBeforeStart
        guard eligible > 0 else { return .nothingArrived }
        return counters.framesDropped * 2 > eligible ? .mostlyLost : .recorded
    }

    /// What a person is told about `source`, or nil when there is nothing to say.
    public func sentence(for source: AudioMixer.Source) -> String? {
        switch (self, source) {
        case (.notRequested, _), (.recorded, _):
            nil
        case (.notAllowed, .system):
            "macOS does not let TaskBar record the Mac's audio, so the recording went on without it."
        case (.notAllowed, .microphone):
            "macOS does not let TaskBar use the microphone, so the recording went on without your voice."
        case (.nothingArrived, .system):
            "No sound from the Mac reached the recording."
        case (.nothingArrived, .microphone):
            "No sound from the microphone reached the recording."
        case (.mostlyLost, .system):
            "Most of the Mac's sound arrived too late to be written, so the recording has little or none of it."
        case (.mostlyLost, .microphone):
            "Most of the microphone's sound arrived too late to be written, so the recording has little or none of it."
        }
    }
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
    /// What each source did to the mixed track: how much of what it delivered was placed on it.
    public var systemAudioCounters = AudioMixer.SourceCounters()
    public var microphoneCounters = AudioMixer.SourceCounters()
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
    /// picture arrived, it held no time at all, or the file is left for the next launch to finish
    /// (`isLeftForRecovery`).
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
    /// The file has sound and no picture at all: the window was minimized or hidden for the whole
    /// recording, say. It is not an ordinary recording and is not presented as one.
    public var hasNoPicture: Bool
    /// Stopping took longer than TaskBar waits, so the recording was left on the disk unfinished.
    /// It is not lost: it is finished the next time TaskBar starts (`file` is nil until then).
    public var isLeftForRecovery: Bool

    public init(
        file: URL?,
        duration: TimeInterval,
        bytes: Int64,
        size: RecordingPixelSize,
        systemAudio: RecordedAudio,
        microphone: RecordedAudio,
        reason: ScreenRecordingEndReason,
        statistics: ScreenRecordingStatistics = ScreenRecordingStatistics(),
        isMovieInsteadOfMP4: Bool = false,
        hasNoPicture: Bool = false,
        isLeftForRecovery: Bool = false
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
        self.hasNoPicture = hasNoPicture
        self.isLeftForRecovery = isLeftForRecovery
    }

    /// What a person should be told about the recording on top of why it ended, in the order they
    /// matter. Empty for an ordinary recording.
    public var notices: [String] {
        var notices: [String] = []
        if isLeftForRecovery {
            notices.append("The recording could not be finished just now. It is saved on the disk and will be finished the next time TaskBar starts.")
        } else if file == nil {
            notices.append("Nothing was recorded, so no file was saved.")
        }
        if file != nil, hasNoPicture {
            notices.append("The file has sound but no picture: the window or the display showed nothing to record.")
        }
        if file != nil, isMovieInsteadOfMP4 {
            notices.append("The file is a QuickTime movie and not an MP4. It is whole and plays in QuickTime and most players.")
        }
        if let sentence = systemAudio.sentence(for: .system) { notices.append(sentence) }
        if let sentence = microphone.sentence(for: .microphone) { notices.append(sentence) }
        return notices
    }
}

/// What to do with the file a recording made, from what it holds.
public enum RecordedFileVerdict: Equatable, Sendable {
    case keep
    /// Whole, but with no picture in it: kept, and said so in the result.
    case keepWithoutPicture
    /// It holds no time at all, so there is nothing in it for anyone.
    case discard

    /// `duration` is nil when it could not be read, which is not evidence that the file is empty:
    /// a file that cannot be read is kept.
    public static func judge(framesWritten: Int, duration: TimeInterval?) -> RecordedFileVerdict {
        if let duration, duration.isFinite, duration <= 0 { return .discard }
        return framesWritten > 0 ? .keep : .keepWithoutPicture
    }
}

/// How long the recorder waits for the parts of stopping that can hang. They are generous on
/// purpose: stopping is what the person is waiting for, but a call that never returns is worse
/// than a recording that is finished at the next launch.
public enum ScreenRecordingLimits {
    /// ScreenCaptureKit stopping the stream. Going on without it is safe: nothing it delivers
    /// afterwards is written.
    public static let captureStop = Duration.seconds(20)
    /// The writer closing the file. If it does not, the partial file is left for recovery.
    public static let writerFinish = Duration.seconds(60)
    /// A stop that arrives during a start waits this long for the start to give up before it
    /// returns anyway. The start still gives up when it wakes.
    public static let startAbort = Duration.seconds(10)
    /// How long a meeting's Stop waits for a screen recording that belongs to it to be finished so
    /// that it can be recorded in the meeting. The usual case takes a fraction of a second; past this
    /// the meeting ends and is saved, and the recording, when it concludes, is found in the
    /// meeting's `recordings/` folder.
    public static let meetingStopWait = Duration.seconds(5)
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
