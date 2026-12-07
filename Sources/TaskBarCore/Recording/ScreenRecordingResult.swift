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
    /// the first picture, and what arrived during a pause is not part of the recording at all. More
    /// than half of the rest dropped is "mostly lost": the first few buffers of a source may be late
    /// while the clocks settle, and that is not worth a warning.
    public static func outcome(requested: Bool, allowed: Bool, counters: AudioMixer.SourceCounters) -> RecordedAudio {
        guard requested else { return .notRequested }
        guard allowed else { return .notAllowed }
        let eligible = counters.framesReceived - counters.framesBeforeStart - counters.framesWhilePaused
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

    /// The same, knowing what was recorded. A window carries only the sound of the app that owns
    /// it, so "nothing arrived" is about that app and not about the Mac.
    public func sentence(for source: AudioMixer.Source, recording target: CaptureTarget?) -> String? {
        if self == .nothingArrived, source == .system, case .window? = target {
            return "No sound from this app reached the recording."
        }
        return sentence(for: source)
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
    /// Seconds the microphone sent nothing for longer than `MicrophoneGapWatch.tolerance`, in a
    /// recording that wanted it.
    public var microphoneGapSeconds: TimeInterval = 0
    /// How many times the microphone's format changed after its first buffer: a device that came or went.
    public var microphoneFormatChanges = 0
    /// The sample rate of the microphone's last buffer, or 0 when none arrived.
    public var microphoneSampleRate: Double = 0
    /// What the leveler did to the microphone, or nil when it was off or there was no microphone.
    public var microphoneLeveler: MicrophoneLeveler.Summary?
    /// When the first picture was captured, in seconds on the host clock (the one `CMClockGetHostTimeClock`
    /// reads), which is where the file's own timeline begins. Nil when no picture arrived.
    public var originHostSeconds: TimeInterval?
    /// How many pauses were made, and for how long in all, whether or not they ended up in the file:
    /// one still going on when the recording ended counts until then, and so does one that was over
    /// before the first picture. What a person is told is `ScreenRecordingResult.pauseCount`.
    public var pauseCount = 0
    public var pausedSeconds: TimeInterval = 0
    /// Where the pauses were, on the capture clock. With `originHostSeconds` this is how a moment that was
    /// timed on that clock (a line of a meeting's transcript, say) is placed in a file that has the pauses
    /// cut out: see `ScreenRecordingResult.fileSeconds(atHostTime:)`.
    public var pauses = RecordingPauses()
    /// Pictures that arrived while paused and were thrown away.
    public var framesWhilePaused = 0
    /// Seconds of the recording during which the screen was off or the Mac was locked (`ScreenDarkness`),
    /// leaving out what fell inside a pause.
    public var screenDarkSeconds: TimeInterval = 0
    /// Each different place the content was said to be in the picture, in the order they came, for
    /// a window recording: what shows that the window was resized. Capped.
    public var frameGeometries: [RecordedFrameGeometry] = []
    /// How many times a recorded window had a new size, and how many of those the picture could not be
    /// adjusted to (ScreenCaptureKit refused the new configuration), which leaves the window where it
    /// was put at the start: at the top-left, scaled to fit and with black where it does not fill.
    public var windowSizeChanges = 0
    public var windowFitFailures = 0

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
    /// What was recorded: the sentence about the Mac's sound depends on it, because a window has
    /// only its own app's. Nil when not known.
    public var target: CaptureTarget?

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
        isLeftForRecovery: Bool = false,
        target: CaptureTarget? = nil
    ) {
        self.target = target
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
        if file != nil, statistics.windowFitFailures > 0 {
            notices.append("The window changed size during the recording and the picture could not follow it. The whole window is in the picture, scaled to fit, and any part it does not fill is black.")
        }
        if file != nil, let sentence = ScreenDarkness.sentence(forDarkSeconds: statistics.screenDarkSeconds) {
            notices.append(sentence)
        }
        return notices + soundNotices
    }

    /// How many times the recording was paused somewhere in the file, which is what its document and
    /// every sentence about pauses say (`recordedPauses`): the same pauses, so a count and a list can
    /// never disagree. `duration` is the time that was recorded, so the time spent paused is not in it.
    ///
    /// A pause still going on when the recording ended is not one of them, and neither is one that was
    /// over before the first picture: the file has nothing after the first and nothing before the
    /// second, so it has no cut there. `statistics.pauseCount` is the tally of every pause made, for
    /// the developer reports.
    public var pauseCount: Int { recordedPauses.count }

    /// How long the recording was paused in all, inside the file: the time that is cut out of it.
    public var pausedSeconds: TimeInterval { recordedPauses.reduce(0) { $0 + $1.length } }

    /// Where in the file a moment on the capture clock (`statistics.originHostSeconds` and
    /// `CMClockGetHostTimeClock` read it) falls, in seconds from the start of the file: the time since the
    /// first picture with every pause taken out. A moment inside a pause is not in the file, and is placed
    /// where the pause began. Nil when no picture was recorded.
    public func fileSeconds(atHostTime time: TimeInterval) -> TimeInterval? {
        guard let origin = statistics.originHostSeconds else { return nil }
        return statistics.pauses.recordedSeconds(at: time, since: origin)
    }

    /// One plain sentence about the pauses, for a place that shows what a recording holds, or nil
    /// when it was never paused. Not a warning: a pause is something the person did.
    public var pauseSentence: String? {
        guard pauseCount > 0, pausedSeconds.isFinite else { return nil }
        let time = ScreenDarkness.words(pausedSeconds)
        return pauseCount == 1
            ? "Paused once for \(time), which is not in the file."
            : "Paused \(pauseCount) times for \(time) in all, which is not in the file."
    }

    /// Everything said about the sounds, in the order they matter: the Mac's, the microphone's, a
    /// microphone that stopped part of the way, and a voice that stayed very quiet. The Mac's sentence
    /// is the plain one, "No sound from the Mac", even for a window and even when it is only a quiet
    /// Mac; what a person should be shown is `soundNoticesWorthSaying`.
    public var soundNotices: [String] {
        [systemAudio.sentence(for: .system)].compactMap { $0 } + microphoneNotices
    }

    /// The sentences about sounds that a person should be shown.
    ///
    /// A display or a region that carried no sound from the Mac says nothing, because that is a quiet
    /// Mac. A window that carried none from its app says "No sound from this app reached the recording",
    /// because the person chose that app: whether no audio arrived at all or, as ScreenCaptureKit does
    /// when nothing plays, it all arrived as silence (`hasSilentSystemAudio`).
    public var soundNoticesWorthSaying: [String] {
        var notices: [String] = []
        if isWindowRecording {
            let heardNothing = systemAudio == .nothingArrived || (systemAudio == .recorded && hasSilentSystemAudio)
            if let sentence = (heardNothing ? RecordedAudio.nothingArrived : systemAudio).sentence(for: .system, recording: target) {
                notices.append(sentence)
            }
        } else if systemAudio != .nothingArrived, let sentence = systemAudio.sentence(for: .system) {
            notices.append(sentence)
        }
        return notices + microphoneNotices
    }

    private var microphoneNotices: [String] {
        var notices: [String] = []
        if let sentence = microphone.sentence(for: .microphone) { notices.append(sentence) }
        // A microphone that never sent anything is told by its own sentence: the gap would repeat it.
        if microphone == .recorded, let sentence = MicrophoneGapWatch.sentence(forGapSeconds: statistics.microphoneGapSeconds) {
            notices.append(sentence)
        }
        if microphone == .recorded, let sentence = statistics.microphoneLeveler?.veryQuietSentence { notices.append(sentence) }
        return notices
    }

    /// A window was recorded, which carries the sound of one app and not of the Mac.
    public var isWindowRecording: Bool {
        if case .window? = target { true } else { false }
    }

    /// The Mac's audio arrived, and every sample of it was zero.
    public var hasSilentSystemAudio: Bool {
        statistics.systemAudioCounters.framesReceived > 0 && statistics.systemAudioPeak < 1e-5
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

    /// What a volume says it has free, in the two ways it says it.
    public struct Availability: Equatable, Sendable {
        /// What Finder shows: free space plus what macOS would purge (caches, local snapshots,
        /// iCloud files that are also in the cloud) to make room for something the person asked for.
        public var forImportantUsage: Int64?
        /// Free space alone, which leaves out everything purgeable.
        public var plain: Int64?

        public init(forImportantUsage: Int64? = nil, plain: Int64? = nil) {
            self.forImportantUsage = forImportantUsage
            self.plain = plain
        }

        /// What a recording can really use: the space for important usage, because a recording is
        /// something the person asked for and macOS makes room for it. On a nearly full disk the plain
        /// figure alone would stop a long recording while Finder shows plenty. When that figure is
        /// missing or zero (a volume that does not know purgeable space) the plain one is used.
        public var usable: Int64? {
            if let forImportantUsage, forImportantUsage > 0 { return forImportantUsage }
            return plain
        }
    }

    /// The free space of the volume `directory` is on, or nothing known when it cannot be read.
    public static func availability(at directory: URL) -> Availability {
        let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return Availability(
            forImportantUsage: values?.volumeAvailableCapacityForImportantUsage,
            plain: values?.volumeAvailableCapacity.map(Int64.init)
        )
    }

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
