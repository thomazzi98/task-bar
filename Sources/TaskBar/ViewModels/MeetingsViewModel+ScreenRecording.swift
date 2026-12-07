import Foundation
import TaskBarCore

/// Where Start was pressed, so that a picker that was closed brings the person back to that card.
enum MeetingStartSurface: Equatable {
    /// The Meetings tab in the popover, which the picker closes.
    case popover
    /// The meeting panel's Ready card, which stays where it is.
    case panel
    /// A shortcut, the menu, a link or the calendar: no card to go back to.
    case other
}

/// What the meetings need of the screen recorder for "Also record the screen", and nothing else. The
/// recorder is joined to the meetings in `ScreenRecordingViewModel.connect(to:)`, the one place that
/// knows both.
struct MeetingScreenStartLink {
    /// Screen recording works on this Mac.
    var isAvailable: @MainActor () -> Bool
    /// Another screen recording is running or being set up, so a second cannot be.
    var isBusy: @MainActor () -> Bool
    /// Opens the picker. Reports how it ended, with what was chosen if something was. Nothing is
    /// recorded by this: the recording begins when the meeting is being recorded.
    var choose: @MainActor (_ completion: @escaping @MainActor (MeetingScreenStart.Choice, CaptureChoice?) -> Void) -> Void
    /// Starts the recording of what was chosen, now that the meeting is being recorded. It belongs to
    /// that meeting, as one started during it does. False when it could not begin.
    var begin: @MainActor (_ choice: CaptureChoice) -> Bool
    /// Shows the card Start was pressed on again, when closing the picker took it away.
    var returnToCard: @MainActor (_ surface: MeetingStartSurface) -> Void
}

extension MeetingsViewModel {
    /// Whether the Ready card offers "Also record the screen".
    var offersScreenRecording: Bool { screenStart?.isAvailable() == true }

    /// Another screen recording is running, which the switch says.
    var screenRecorderIsBusy: Bool { screenStart?.isBusy() == true }

    /// What the notice adds to the Ready card's height when Start did nothing. The switch itself is
    /// in the card's usual height.
    var screenRowHeight: Double {
        guard offersScreenRecording, phase.canStart || phase == .preparing, screenNotice != nil else { return 0 }
        return AlsoRecordScreenRow.noticeHeight
    }

    /// Opens the picker and, once something is chosen, starts the meeting; closing the picker starts
    /// nothing and says so on the card.
    func chooseScreen(thenStartFrom surface: MeetingStartSurface) {
        guard let start = screenStart else {
            beginRecording()
            return
        }
        isChoosingScreen = true
        start.choose { [weak self] choice, capture in
            guard let self else { return }
            isChoosingScreen = false
            if let notice = MeetingScreenStart.notice(for: choice) {
                screenNotice = notice
                // The Ready card grows by the notice.
                panelPresenter?.phaseDidChange(phase)
                start.returnToCard(surface)
                return
            }
            // Something else began a meeting while the picker was open.
            guard phase.canStart else { return }
            beginRecording(withScreen: capture)
        }
    }

    /// The meeting is being recorded: the screen recording that was chosen for it begins.
    func beginPendingScreenRecording() {
        guard let choice = pendingScreen else { return }
        pendingScreen = nil
        if screenStart?.begin(choice) != true { showToast(MeetingScreenStart.screenDidNotStart) }
    }

    /// A recording that belongs to a meeting finished after the meeting was saved, which its Stop does
    /// not wait for: the entry goes into the saved document and its lines into the transcript
    /// (`MeetingLateRecording`). Returns whether it was written.
    ///
    /// Not while the meeting is still being recorded: its session owns the document, and would write
    /// its own copy over this one. A summary being written is no reason to wait, and is the usual case
    /// (it starts as the meeting is saved, and a recording that took long enough to finish late is
    /// still being made then): the job reads the document again after the Claude turn and before
    /// saving it, on the main actor like this, so the entry is not lost to it.
    func recordLateScreenRecording(_ entry: MeetingScreenRecording, in folder: MeetingFolder) -> Bool {
        if let session, session.folder.name == folder.name, !session.hasEnded { return false }
        do {
            let outcome = try MeetingLateRecording.add(entry, to: folder, in: store)
            if outcome == .added(transcriptMarked: false), entry.offsetSeconds != nil {
                Log.recording.error("a late recording was added to its meeting, but the transcript could not be made again")
            }
        } catch {
            Log.recording.error("a late recording could not be added to its meeting: \(Log.describe(error), privacy: .public)")
            return false
        }
        refreshHistory()
        return true
    }
}
