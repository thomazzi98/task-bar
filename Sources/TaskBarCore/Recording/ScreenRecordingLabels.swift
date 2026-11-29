import Foundation

/// Why a recording could not start, in words for the banner, and whether the fix is a switch in
/// System Settings.
public struct ScreenRecordingProblem: Equatable, Sendable {
    public var message: String
    /// The fix is in System Settings > Privacy & Security: the notice offers to open it.
    public var offersPrivacySettings: Bool

    public init(message: String, offersPrivacySettings: Bool) {
        self.message = message
        self.offersPrivacySettings = offersPrivacySettings
    }

    public init(failure: ScreenRecordingFailure) {
        message = failure.sentence
        offersPrivacySettings = failure == .notPermitted
    }
}

/// The words the screen recorder uses in more than one place, kept in one so they cannot drift.
public enum ScreenRecordingLabels {
    /// What the stop icon's tooltip and accessibility label say. It is the only thing the icon
    /// does, so it says exactly that.
    public static let stopIconHelp = "Stop the screen recording"
    public static let finishingIconHelp = "Finishing the screen recording"

    /// The right-click menu of TaskBar's icon. Titles are written the way macOS writes menu items.
    public static let startMenuItem = "Record Screen…"
    /// "Stop Screen Recording, 2:14": the time is worked out when the menu opens, as the meeting's is.
    public static func stopMenuItem(elapsed: TimeInterval) -> String {
        "Stop Screen Recording, \(TranscriptMarkdown.timecode(elapsed))"
    }
    public static func menuItem(for phase: ScreenRecordingPhase, elapsed: TimeInterval) -> (title: String, isEnabled: Bool) {
        switch phase {
        case .idle: (startMenuItem, true)
        case .choosing: ("Choosing What to Record…", false)
        case .starting: ("Starting the Screen Recording…", false)
        case .recording: (stopMenuItem(elapsed: elapsed), true)
        case .finishing: ("Finishing the Screen Recording…", false)
        }
    }

    /// The meeting panel's `…` menu.
    public static let startPanelItem = "Record the Screen…"
    public static let stopPanelItem = "Stop Screen Recording"

    /// The popover's strip and the Meetings tab's card.
    public static func stripTitle(for phase: ScreenRecordingPhase) -> String {
        phase == .finishing ? "Finishing the recording" : "Recording screen"
    }

    /// What the mark in the meeting's strip says while the screen is being recorded too.
    public static let meetingStripMarkHelp = "The screen is being recorded too"

    /// The Meetings tab's card, idle.
    public static let cardTitle = "Record the screen"
    public static let cardDetail = "Display, window or area, with sound."

    /// The meeting's own screen recordings, and what deleting a meeting does to them.
    public static func deleteMeetingHelp(screenRecordings: Int) -> String {
        guard screenRecordings > 0 else { return "Move this meeting's folder to the Trash and delete its Claude session" }
        let recordings = screenRecordings == 1 ? "its screen recording" : "its \(screenRecordings) screen recordings"
        return "Move this meeting's folder, with \(recordings), to the Trash and delete its Claude session"
    }

    /// What is said once the meeting is in the Trash.
    public static func meetingMovedToTrash(screenRecordings: Int) -> String {
        switch screenRecordings {
        case ...0: "Moved to the Trash"
        case 1: "Moved to the Trash, with its screen recording"
        default: "Moved to the Trash, with its \(screenRecordings) screen recordings"
        }
    }

    /// The label of a recording whose file is gone.
    public static let missingFile = "The file is not there any more"
}
