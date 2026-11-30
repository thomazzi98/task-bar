import Foundation
import TaskBarCore

/// What `--screen-flow --meeting <audio> --start-together` checks of "Also record the screen": that a
/// Start whose picker is closed starts neither the meeting nor the recording and says so, and that a
/// Start whose picker chooses something starts the meeting and then the recording, which belongs to
/// the meeting as one started during it does.
///
/// The picker is not clicked: a developer command answers it, once with nothing and once with the
/// target of the run, through the same completion the real picker uses.
extension ScreenFlowRun {
    /// Start with the switch on and the picker closed without a choice.
    func declinedStartTogether(
        meetings: MeetingsViewModel, screen: ScreenRecordingViewModel, icon: ScreenRecordingStatusItem, paths: AppPaths
    ) async throws {
        print("\n== Also record the screen, and the picker is closed without a choice ==")
        meetings.draft.recordsScreen = true
        screen.choiceForCommand = { nil }
        meetings.startRecording(from: .panel)
        check("Start is waiting for the picker, and the meeting has not started", meetings.isChoosingScreen && meetings.phase == .idle)
        try await wait("the picker to be answered", timeout: .seconds(10), until: { !meetings.isChoosingScreen })
        check("the meeting did not start", meetings.phase == .idle && meetings.session == nil)
        check("the screen recorder is idle and no stop icon appeared", screen.phase == .idle && !icon.isShown)
        let folders = MeetingStore(root: paths.meetingsDirectory).list()
        check("no meeting folder was made", folders.isEmpty)
        check("the card says nothing was started", meetings.screenNotice?.contains("nothing was started") == true)
        if let notice = meetings.screenNotice { print("card says:         \(notice)") }
        check("the switch is still on, so the next Start asks again", meetings.draft.recordsScreen)
        check("nothing was kept or said by the screen recorder", screen.lastOutcome == nil && screen.problem == nil && banners.isEmpty)
        meetings.screenNotice = nil
        meetings.draft.recordsScreen = false
    }

    /// Start with the switch on and the picker choosing `choice`. Returns once the meeting is being
    /// recorded; the screen recording follows by itself.
    func startTogether(choice: CaptureChoice, meetings: MeetingsViewModel, screen: ScreenRecordingViewModel) {
        print("\n== Also record the screen, and the picker chooses ==")
        meetings.draft.recordsScreen = true
        screen.choiceForCommand = { choice }
        togetherAskedAt = .now
        meetings.startRecording(from: .panel)
    }

    /// The recording that followed the meeting's start.
    func checkTogetherStarted(meetings: MeetingsViewModel, screen: ScreenRecordingViewModel) {
        let gap = togetherAskedAt.map { ContinuousClock.now - $0 }
        let seconds = gap.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 } ?? 0
        print("start together:    the recording was running \(String(format: "%.2f", seconds)) s after Start was pressed")
        check("the switch went back off for the next meeting", !meetings.draft.recordsScreen)
        check("the screen recording is running and belongs to the meeting", screen.phase == .recording && screen.belongsToMeeting)
        check("it did not count down: a start with a meeting never does", screen.countdownRemaining == nil && !screen.countdownWindow.isShown)
    }
}
