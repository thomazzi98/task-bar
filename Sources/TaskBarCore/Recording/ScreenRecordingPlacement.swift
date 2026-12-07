import Foundation

/// The meeting being recorded, as far as the screen recorder needs to know it.
public struct LiveMeetingRecording: Equatable, Sendable {
    public var id: UUID
    public var folder: MeetingFolder
    /// The meeting's own clock, in seconds, at the moment this was asked for. Nil when it is not known.
    public var meetingTime: TimeInterval?

    public init(id: UUID, folder: MeetingFolder, meetingTime: TimeInterval? = nil) {
        self.id = id
        self.folder = folder
        self.meetingTime = meetingTime
    }
}

/// Where a recording's first frame falls on its meeting's transcript.
public enum ScreenRecordingOffset {
    /// The meeting's clock when the recording was requested, plus what the start took. The first is
    /// read then, and not when the entry is written: that is after the file has been finished, which
    /// is as late as the recording was long. Nor is it the difference of two dates, because the
    /// meeting's clock stops while the Mac sleeps and the calendar does not.
    public static func seconds(meetingTimeAtRequest: TimeInterval, requestedAt: Date, firstFrameAt: Date) -> TimeInterval {
        max(meetingTimeAtRequest, 0) + max(firstFrameAt.timeIntervalSince(requestedAt), 0)
    }
}

/// Where a screen recording goes, decided when it starts, and what that means for the rest of it.
///
/// A recording that starts while a meeting is being recorded belongs to that meeting: it is written
/// in the meeting's folder, listed in the meeting, and stopped with it. One that was already
/// running when a meeting starts stays on its own, which is why this is decided once, at the start,
/// and kept.
public struct ScreenRecordingPlacement: Equatable, Sendable {
    /// The folder the file is written to.
    public var folder: URL
    /// The meeting it belongs to, or nil for one on its own.
    public var meeting: LiveMeetingRecording?
    /// Finder shows the file when the person ends the recording. Never for a recording that belongs
    /// to a meeting: it is listed in that meeting, and nothing should pop up over a call.
    public var revealsWhenDone: Bool

    public init(folder: URL, meeting: LiveMeetingRecording?, revealsWhenDone: Bool) {
        self.folder = folder
        self.meeting = meeting
        self.revealsWhenDone = revealsWhenDone
    }

    public var belongsToMeeting: Bool { meeting != nil }

    /// What the picker says while a meeting is being recorded, so nobody is surprised by where the
    /// file ends up.
    public static let meetingNote = "This recording will be saved with the meeting in progress."

    /// The line under the picker's buttons, which is shown before anything is decided: only a
    /// recording that will belong to a meeting needs one.
    public static func pickerNote(meetingIsLive: Bool) -> String? { meetingIsLive ? meetingNote : nil }

    /// - Parameters:
    ///   - meeting: The meeting being recorded now, if one is.
    ///   - recordingsFolder: Where a recording on its own is saved.
    ///   - revealsInFinder: The setting "Show the file in Finder when a recording ends".
    public static func decide(
        meeting: LiveMeetingRecording?,
        recordingsFolder: URL,
        revealsInFinder: Bool
    ) -> ScreenRecordingPlacement {
        if let meeting {
            return ScreenRecordingPlacement(folder: meeting.folder.recordingsDirectory, meeting: meeting, revealsWhenDone: false)
        }
        return ScreenRecordingPlacement(folder: recordingsFolder, meeting: nil, revealsWhenDone: revealsInFinder)
    }
}
