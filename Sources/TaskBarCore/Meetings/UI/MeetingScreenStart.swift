import Foundation

/// What Start does when the Ready card's "Also record the screen" is on: the meeting and a screen
/// recording begin together, from one gesture.
///
/// The picker comes first, because a recording of the screen only ever starts from what the person
/// chose in it. Choosing starts both. Closing it starts neither and says so on the card, so nobody
/// is left wondering why nothing happened, or finds a meeting recording that they only wanted to
/// look at. The rules are plain values so that each case can be tested without a screen.
public enum MeetingScreenStart {
    /// What Start does now.
    public enum Plan: Equatable, Sendable {
        /// Start the meeting, which is all the card asked for or all there is to do.
        case meetingOnly
        /// Open the picker; start the meeting once something is chosen.
        case chooseScreenFirst
        /// The meeting starts, and the screen is not recorded because a recording is already running or
        /// being set up. That one stays on its own: it is not taken into the meeting, and a second cannot
        /// start beside it.
        case meetingOnlyBecauseTheScreenIsBusy
    }

    public static func plan(recordsScreen: Bool, screenRecordingIsAvailable: Bool, screenRecorderIsBusy: Bool) -> Plan {
        guard recordsScreen, screenRecordingIsAvailable else { return .meetingOnly }
        return screenRecorderIsBusy ? .meetingOnlyBecauseTheScreenIsBusy : .chooseScreenFirst
    }

    /// How the picker ended.
    public enum Choice: Equatable, Sendable {
        case chosen
        /// Closed with Escape, the shortcut again, or by the system (another app came forward, the
        /// displays changed).
        case cancelled
        /// Screen Recording is not allowed, so no picker was shown. The text is what the person is told
        /// about that (it is the same sentence the screen recorder says on its own).
        case notAllowed(String)
    }

    /// What the card says when the meeting was not started because the screen was not chosen, or nil
    /// when it was.
    public static func notice(for choice: Choice) -> String? {
        switch choice {
        case .chosen: nil
        case .cancelled:
            "No screen was chosen, so nothing was started. Turn off “Also record the screen” to start the meeting alone."
        case .notAllowed(let reason):
            "Nothing was started. \(reason)"
        }
    }

    /// The switch on the Ready card.
    public static let switchTitle = "Also record the screen"

    /// The line under the switch: what Start will do.
    public static let switchDetail = "Start opens the picker first. Choosing starts both; closing it starts neither."

    /// The line under the switch while another screen recording is running or being set up.
    public static let switchBusyDetail = "A screen recording is already running. It stays on its own, and the meeting starts without another."

    /// The toast when the meeting started alone for that reason.
    public static let startedWithoutTheScreen = "The meeting started. The screen recording that was already running stays on its own."

    /// The picker's note: where the recording will go, and that it begins with the meeting.
    public static let pickerNote = "This recording starts with the meeting and is saved with it."

    /// The toast when the meeting is recording and the screen recording could not begin: something
    /// else started one in the meantime, or what was chosen is gone.
    public static let screenDidNotStart = "The meeting is recording, but the screen recording could not start."
}
