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

    /// The meeting a recording was to be saved with has no folder that can be used. The person never
    /// chose that folder, so the sentence does not send them to check one.
    public static let meetingFolderUnusable = ScreenRecordingProblem(
        message: "The meeting's folder is not there or cannot be written to, so the screen could not be recorded with the meeting.",
        offersPrivacySettings: false
    )

    /// - Parameter savedWithMeeting: The recording was to be saved in a meeting's folder, which the
    ///   person did not choose: an unusable folder is said as the meeting's and not as theirs.
    public init(failure: ScreenRecordingFailure, savedWithMeeting: Bool = false) {
        if savedWithMeeting, failure == .destinationNotWritable {
            self = .meetingFolderUnusable
            return
        }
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
        // A start can be given up, and the same keys do it.
        case .starting: (cancelMenuItem, true)
        case .recording: (stopMenuItem(elapsed: elapsed), true)
        case .finishing: ("Finishing the Screen Recording…", false)
        }
    }

    public static let cancelMenuItem = "Cancel Screen Recording"

    /// The right-click menu's way to the recordings: the list when the Meetings tab is on, and the
    /// recordings folder in Finder when it is off, because the list lives in that tab.
    public static let recordingsMenuItem = "Screen Recordings"

    /// The meeting panel's `…` menu.
    public static let startPanelItem = "Record the Screen…"
    public static let stopPanelItem = "Stop Screen Recording"

    /// The panel's entry for the phase: start, stop, or cancel while the recorder starts. The ones
    /// that wait are the start entry, disabled, since nothing else can be asked of them.
    public static func panelItem(for phase: ScreenRecordingPhase) -> (title: String, isEnabled: Bool) {
        switch phase {
        case .idle: (startPanelItem, true)
        case .starting: (cancelMenuItem, true)
        case .recording: (stopPanelItem, true)
        case .choosing, .finishing: (startPanelItem, false)
        }
    }

    /// The popover's strip and the Meetings tab's card.
    public static func stripTitle(for phase: ScreenRecordingPhase) -> String {
        phase == .finishing ? "Finishing the recording" : "Recording screen"
    }

    /// What TaskBar's own icon says while a screen recording runs and the stop icon cannot be seen.
    public static let mainIconMarkHelp = "a screen recording is running"
    public static let mainIconMarkSymbol = "record.circle"

    /// What the notice says when a crash left recordings and they were finished at launch. It names
    /// the list only when the Meetings tab, which holds it, is on.
    public static func recoveryNotice(recovered: Int, listIsReachable: Bool) -> String {
        let place = listIsReachable ? "Find \(recovered == 1 ? "it" : "them") in Meetings > Screen recordings." : "Find \(recovered == 1 ? "it" : "them") in the recordings folder."
        return recovered == 1
            ? "A recording that the last run left unfinished was saved. \(place)"
            : "\(recovered) recordings that the last run left unfinished were saved. \(place)"
    }

    /// Why a recording stopped when the Mac went to sleep. It is said like the other reasons that
    /// end a recording the person did not stop.
    public static let stoppedForSleep = "The Mac went to sleep, so the recording stopped. What was recorded is saved."

    /// What the mark in the meeting's strip says while the screen is being recorded too.
    public static let meetingStripMarkHelp = "The screen is being recorded too"

    /// The same mark while the meeting is paused: the pause is the meeting's, and the screen
    /// recording does not follow it.
    public static func stripMarkHelp(meetingIsPaused: Bool) -> String {
        meetingIsPaused ? "The screen is still being recorded: pausing the meeting does not pause it." : meetingStripMarkHelp
    }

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
