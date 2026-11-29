import Foundation

/// What the person is told about a recording that has ended: what was kept, and anything that is
/// not what they asked for.
///
/// It is made from the recorder's result and nothing else, so what is said about a window that was
/// closed, a microphone macOS did not allow or a file that could not be made into an MP4 can be
/// tested without recording anything.
public struct ScreenRecordingOutcome: Equatable, Sendable {
    /// What was recorded, as the picker named it: a display, an application or "Region".
    public var subject: String
    /// The saved file, or nil when nothing could be saved.
    public var file: URL?
    public var duration: TimeInterval
    public var bytes: Int64
    public var microphone: RecordedAudio
    public var systemAudio: RecordedAudio
    /// The recording ended by itself: the person did not stop it.
    public var endedByItself: Bool
    /// What is not as expected, one sentence each: why it ended early, a microphone that was not
    /// recorded, a file that is a QuickTime movie. Empty for a recording that went as asked.
    public var notices: [String]

    public init(result: ScreenRecordingResult, subject: String, endedByItself: Bool) {
        self.subject = subject
        file = result.file
        duration = result.duration
        bytes = result.bytes
        microphone = result.microphone
        systemAudio = result.systemAudio
        self.endedByItself = endedByItself
        notices = Self.notices(for: result, endedByItself: endedByItself)
    }

    private static func notices(for result: ScreenRecordingResult, endedByItself: Bool) -> [String] {
        // Nothing was saved, so "what was recorded is saved" would be false, and whether the
        // microphone was heard says nothing.
        guard result.file != nil else {
            return ["The recording ended before anything was captured, so there is no file."]
        }
        var lines: [String] = []
        // The person who pressed Stop knows why it ended. One that ended by itself, or from the
        // macOS menu, is told.
        if endedByItself { lines.append(result.reason.sentence) }
        switch result.microphone {
        case .notAllowed:
            lines.append("Your microphone was not recorded: macOS does not let TaskBar use it. Turn it on in System Settings > Privacy & Security > Microphone.")
        case .nothingArrived:
            lines.append("Your microphone was on, but no sound came from it.")
        case .notRequested, .recorded:
            break
        }
        if result.isMovieInsteadOfMP4 {
            lines.append("Saved as a QuickTime movie, because it could not be made into an MP4. It plays in QuickTime and most players.")
        }
        return lines
    }

    public var isEmpty: Bool { notices.isEmpty }

    /// Nothing could be saved.
    public var savedNothing: Bool { file == nil }

    /// A banner for what ended by itself or came out short of what was asked, or nil when the
    /// person stopped a recording that went as asked and was shown the file. Said once.
    public var notification: (title: String, body: String)? {
        guard !notices.isEmpty else { return nil }
        let title = endedByItself ? "Screen recording ended" : "Screen recording saved"
        return (title, notices.joined(separator: " "))
    }

    /// The sentence a row keeps until the list is opened again.
    public var rowNote: String? {
        notices.isEmpty ? nil : notices.joined(separator: " ")
    }

    /// What a meeting's document records of this recording, or nil when there is no file or the
    /// file is not in the meeting's `recordings/` folder (a document must not name a file it
    /// does not own).
    public func meetingEntry(startedAt: Date, in folder: MeetingFolder) -> MeetingScreenRecording? {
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
            // Only why it ended early: the other notices are about the moment, and the entry's own
            // sounds say what was heard.
            endNote: endedByItself ? notices.first : nil
        )
    }
}
