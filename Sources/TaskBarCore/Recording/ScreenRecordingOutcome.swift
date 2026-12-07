import Foundation

extension RecordedAudio {
    /// The engine's sentence for what a source did, or nil when there is nothing worth saying. A
    /// Mac that plays nothing delivers no audio at all, which is the usual case and not a fault, so
    /// that one is left out; a microphone that gave nothing is not.
    public func noticeWorthSaying(for source: AudioMixer.Source) -> String? {
        if self == .nothingArrived, source == .system { return nil }
        return sentence(for: source)
    }
}

extension MeetingRecordedSound {
    /// What the engine calls the same thing, to ask it for its sentence.
    public var audio: RecordedAudio {
        switch self {
        case .notRequested: .notRequested
        case .recorded: .recorded
        case .notAllowed: .notAllowed
        case .nothingArrived: .nothingArrived
        case .mostlyLost: .mostlyLost
        }
    }
}

/// What the person is told about a recording that has ended: what was kept, and anything that is
/// not what they asked for.
///
/// It is made from the recorder's result and nothing else, so what is said about a window that was
/// closed, a microphone macOS did not allow, sound that was mostly lost, a file with no picture or
/// one that is left for the next launch to finish can be tested without recording anything. The
/// sentences about the recording itself and its sounds are the engine's
/// (`ScreenRecordingResult.notices`); this adds why it ended, when the person did not end it.
public struct ScreenRecordingOutcome: Equatable, Sendable {
    /// What was recorded, as the picker named it: a display, an application or "Region".
    public var subject: String
    /// The saved file, or nil when there is none now: nothing was recorded, or it is left for the
    /// next launch to finish (`isLeftForRecovery`).
    public var file: URL?
    public var duration: TimeInterval
    public var bytes: Int64
    public var microphone: RecordedAudio
    public var systemAudio: RecordedAudio
    /// The recording ended by itself: the person did not stop it.
    public var endedByItself: Bool
    /// Stopping took longer than TaskBar waits, so the file is finished the next time it starts.
    /// There is no file yet, and that is not a failure.
    public var isLeftForRecovery: Bool
    /// The file has sound and no picture.
    public var hasNoPicture: Bool
    /// What is not as expected about the recording itself, one sentence each: why it ended, no
    /// picture, a QuickTime movie, a file left for later. What a meeting's document keeps.
    public var recordingNotices: [String]
    /// The sentences about its sounds: refused, silent, or mostly lost.
    public var soundNotices: [String]
    /// The person gave up while it started and nothing was left: nothing to show and nothing to say.
    public var isCancelledBeforeStarting: Bool
    /// The pauses that are cut out of the file, as a meeting's document keeps them. One still going on
    /// when the recording ended is not among them: the file ends where it began.
    public var pauses: [RecordedPause]
    /// How many times the recording was paused and for how long in all, which is what `pauses` adds up
    /// to, so the sentence and the document cannot disagree.
    public var pauseCount: Int
    public var pausedSeconds: TimeInterval

    /// - Parameters:
    ///   - endedByItself: The person did not stop it: it ended on its own, from the macOS menu, or
    ///     because the Mac went to sleep.
    ///   - endedForSleep: The Mac went to sleep and the recording was stopped for it. It is reported
    ///     as one the person did not stop, with its own sentence (the recorder only knows it was stopped).
    ///   - cancelledDuringStart: The person gave up a recording while it was still starting. If that
    ///     left no file there is nothing to say: they asked for it.
    public init(
        result: ScreenRecordingResult,
        subject: String,
        endedByItself: Bool,
        endedForSleep: Bool = false,
        cancelledDuringStart: Bool = false
    ) {
        self.subject = subject
        file = result.file
        duration = result.duration
        bytes = result.bytes
        microphone = result.microphone
        systemAudio = result.systemAudio
        self.endedByItself = endedByItself || endedForSleep
        isCancelledBeforeStarting = cancelledDuringStart && result.file == nil && !result.isLeftForRecovery
        isLeftForRecovery = result.isLeftForRecovery
        hasNoPicture = result.hasNoPicture
        pauses = result.recordedPauses
        pauseCount = result.pauseCount
        pausedSeconds = result.pausedSeconds

        // The engine lists the recording's own sentences and the sounds' together; they are kept
        // apart here because a meeting's document says the sounds through fields of their own.
        let engineSounds = result.soundNotices
        var lines = result.notices.filter { !engineSounds.contains($0) }
        // The person who pressed Stop knows why it ended. One that ended by itself, or from the
        // macOS menu, is told. "What was recorded is saved" would be false of one with no file.
        if endedByItself || endedForSleep, result.file != nil {
            // The recorder was stopped for the sleep, so it says the person stopped it; unless it had
            // already ended for a reason of its own.
            let reason = endedForSleep && result.reason == .stoppedByPerson ? ScreenRecordingLabels.stoppedForSleep : result.reason.sentence
            lines.insert(reason, at: 0)
        }
        recordingNotices = isCancelledBeforeStarting ? [] : lines
        // Whether a sound was heard says nothing about a recording that has no file.
        // The engine's own choice of what is worth saying: a quiet Mac is not, a window whose app
        // gave no sound is, and so are a microphone that stopped and a voice that stayed too quiet.
        soundNotices = result.file == nil || isCancelledBeforeStarting ? [] : result.soundNoticesWorthSaying
    }

    /// Everything that is not as expected, the recording's own sentences first.
    public var notices: [String] { recordingNotices + soundNotices }

    public var isEmpty: Bool { notices.isEmpty }

    /// What was paused, in one plain sentence, or nil when the recording never was. Not a notice: a
    /// pause is what the person did, so it raises no banner and is not kept as a warning, but the
    /// file is shorter than the time it took and the outcome says why.
    public var pauseSentence: String? {
        file == nil ? nil : ScreenRecordingLabels.pauseSentence(count: pauseCount, seconds: pausedSeconds)
    }

    /// Nothing was saved and nothing is waiting to be: there is no recording.
    public var savedNothing: Bool { file == nil && !isLeftForRecovery }

    /// A banner for what ended by itself or came out short of what was asked, or nil when the
    /// person stopped a recording that went as asked and was shown the file. Said once.
    public var notification: (title: String, body: String)? {
        guard !notices.isEmpty else { return nil }
        let title = if isLeftForRecovery {
            "Screen recording not finished yet"
        } else if endedByItself {
            "Screen recording ended"
        } else {
            "Screen recording saved"
        }
        return (title, notices.joined(separator: " "))
    }

    /// The sentence a row keeps until the list is opened again.
    public var rowNote: String? {
        notices.isEmpty ? nil : notices.joined(separator: " ")
    }

    /// What a meeting's document records of this recording, or nil when there is no file or the
    /// file is not in the meeting's `recordings/` folder (a document must not name a file it
    /// does not own).
    public func meetingEntry(startedAt: Date, in folder: MeetingFolder, offsetSeconds: TimeInterval? = nil) -> MeetingScreenRecording? {
        guard let file else { return nil }
        let directory = folder.recordingsDirectory.standardizedFileURL.path
        let path = file.standardizedFileURL.path
        guard path.hasPrefix(directory + "/") else { return nil }
        return MeetingScreenRecording(
            file: "recordings/" + String(path.dropFirst(directory.count + 1)),
            subject: subject,
            startedAt: startedAt,
            durationSeconds: duration,
            bytes: bytes,
            microphone: MeetingRecordedSound(microphone),
            systemAudio: MeetingRecordedSound(systemAudio),
            // What is worth knowing about the file later: why it ended, no picture, a movie. The
            // sounds say themselves, through the entry's own fields.
            endNote: recordingNotices.isEmpty ? nil : recordingNotices.joined(separator: " "),
            offsetSeconds: offsetSeconds,
            pauses: pauses
        )
    }
}
