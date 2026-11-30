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

    /// What the stop icon's tooltip and accessibility label say while the recording is paused. A left
    /// click still stops it, which the sentence says so nobody stops a recording meaning to resume.
    public static let pausedIconHelp = "Paused. Click to stop the screen recording; right-click to resume."

    /// The icon's tooltip and label for the phase it is shown in.
    public static func iconHelp(for phase: ScreenRecordingPhase) -> String {
        switch phase {
        case .paused: pausedIconHelp
        case .finishing: finishingIconHelp
        default: stopIconHelp
        }
    }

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
        // A countdown and a start can be given up, and the same keys do it.
        case .countingDown, .starting: (cancelMenuItem, true)
        case .recording, .paused: (stopMenuItem(elapsed: elapsed), true)
        case .finishing: ("Finishing the Screen Recording…", false)
        }
    }

    public static let cancelMenuItem = "Cancel Screen Recording"

    /// "Pause Screen Recording" while it is being written, "Resume Screen Recording" while it is
    /// paused, and nothing in any other phase: there is nothing to pause. Both menus use it.
    public static func pauseMenuItem(for phase: ScreenRecordingPhase) -> String? {
        switch phase {
        case .recording: "Pause Screen Recording"
        case .paused: "Resume Screen Recording"
        default: nil
        }
    }

    /// One entry of the menu the stop icon shows on a right click.
    public struct IconMenuEntry: Equatable, Sendable {
        public enum Action: Equatable, Sendable { case pauseOrResume, stop }
        public var title: String
        public var action: Action

        public init(title: String, action: Action) {
            self.title = title
            self.action = action
        }
    }

    /// What a right click on the stop icon offers: pause or resume, and stop with the recorded time.
    /// A left click stops, so the menu is where the rest of the controls are. Nothing while the file
    /// is being finished, when there is nothing left to do.
    public static func iconMenu(for phase: ScreenRecordingPhase, elapsed: TimeInterval) -> [IconMenuEntry] {
        guard let pause = pauseMenuItem(for: phase) else { return [] }
        return [
            IconMenuEntry(title: pause, action: .pauseOrResume),
            IconMenuEntry(title: stopMenuItem(elapsed: elapsed), action: .stop)
        ]
    }

    /// The tooltip of the pause button on the card and the strip. While a meeting is being recorded
    /// it says that the meeting is a separate thing: pausing one does not pause the other.
    public static func pauseButtonHelp(for phase: ScreenRecordingPhase, belongsToMeeting: Bool) -> String {
        let action = phase == .paused ? "Resume the screen recording" : "Pause the screen recording; what is paused is left out of the file"
        return belongsToMeeting ? action + ". The meeting keeps recording either way." : action
    }

    /// The shortcut's row in Settings.
    public static let pauseShortcutTitle = "Pause or resume the screen recording"

    /// The line under the keys that are captured only while something records: the meeting's keys while a
    /// meeting is being recorded, and the pause key for as long as a screen recording runs. Each kind is
    /// named only when its keys are listed.
    public static func onlyWhileRecordingCaption(meetings: Bool, screen: Bool) -> String {
        switch (meetings, screen) {
        case (true, true):
            "The meeting's keys are captured only while a meeting is being recorded, and the pause key only while the screen is being recorded."
        case (false, true):
            "The pause key is captured only while the screen is being recorded."
        default:
            "These keys are captured only while a meeting is being recorded."
        }
    }

    /// What the outcome and a meeting's row say of the pauses, or nil when there were none: the video
    /// is shorter than the time it took, and a person looking at its length would wonder why.
    public static func pauseSentence(count: Int, seconds: TimeInterval) -> String? {
        guard count > 0, seconds.isFinite, seconds > 0 else { return nil }
        let time = ScreenDarkness.words(seconds)
        return count == 1 ? "Paused once, \(time) left out." : "Paused \(count) times, \(time) left out."
    }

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
        case .countingDown, .starting: (cancelMenuItem, true)
        case .recording, .paused: (stopPanelItem, true)
        case .choosing, .finishing: (startPanelItem, false)
        }
    }

    /// The popover's strip and the Meetings tab's card.
    public static func stripTitle(for phase: ScreenRecordingPhase) -> String {
        switch phase {
        case .finishing: "Finishing the recording"
        case .paused: "Screen recording paused"
        default: "Recording screen"
        }
    }

    /// The meeting's strip, beside its own mark, while the screen recording is paused.
    public static let meetingStripPausedMarkHelp = "The screen recording is paused. The meeting is still being recorded."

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
