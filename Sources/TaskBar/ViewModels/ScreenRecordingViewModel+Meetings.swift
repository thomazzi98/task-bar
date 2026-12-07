import Foundation
import TaskBarCore

extension ScreenRecordingViewModel {
    /// Joins the recorder and the meetings, in both directions, and nowhere else: the recorder asks
    /// which meeting is being recorded and says which file belongs to it, and the meeting asks the
    /// recorder to finish before it saves. The two share no audio and no state; this is all they
    /// know of each other. The app and the developer commands connect them the same way.
    func connect(to meetings: MeetingsViewModel) {
        meetingLink = ScreenRecordingMeetingLink(
            liveMeeting: { [weak meetings] in
                // A meeting that is being stopped is on its way out: a recording that starts now is its own.
                guard let meetings, meetings.phase.isLive, !meetings.isStopping, let session = meetings.session else { return nil }
                return LiveMeetingRecording(id: session.meeting.id, folder: session.folder, meetingTime: session.meetingTime())
            },
            attach: { [weak meetings] entry, meetingID in
                guard let session = meetings?.session, session.meeting.id == meetingID else { return false }
                return session.attach(screenRecording: entry)
            },
            attachToSaved: { [weak meetings] entry, folder in
                meetings?.recordLateScreenRecording(entry, in: folder) ?? false
            },
            meetingPhase: { [weak meetings] in meetings?.phase ?? .idle },
            forget: { [weak meetings] file, folderName in
                guard let meetings else { return }
                // The meeting being recorded, or one whose summary is being written, owns its
                // document: a write from here would be overwritten, or would overwrite. The row
                // then shows the recording as missing, which is true.
                if meetings.session?.folder.name == folderName, meetings.phase.isLive { return }
                if meetings.busyEntries.contains(folderName) { return }
                let store = meetings.store
                let folder = MeetingFolder(url: store.root.appendingPathComponent(folderName, isDirectory: true))
                guard var meeting = store.load(folder), meeting.removeScreenRecording(at: file, in: folder) else { return }
                do {
                    try store.save(meeting, in: folder)
                } catch {
                    Log.recording.error("a recording could not be forgotten in its meeting: \(Log.describe(error), privacy: .public)")
                }
                meetings.refreshHistory()
            },
            meetingsRoot: { [weak meetings] in meetings?.meetingsRoot ?? FileManager.default.temporaryDirectory },
            store: { [weak meetings] in meetings?.store },
            openMeeting: { [weak meetings] folderName in
                meetings?.refreshHistory()
                meetings?.selectMeeting(folderName)
            },
            endedForSleep: { [weak meetings] in meetings?.screenRecordingEndedForSleep() }
        )
        meetings.screenStart = MeetingScreenStartLink(
            isAvailable: { [weak self] in self?.isAvailable == true },
            isBusy: { [weak self] in self?.phase.isBusy == true },
            choose: { [weak self] completion in
                guard let self else {
                    completion(.cancelled, nil)
                    return
                }
                chooseForMeeting(completion)
            },
            begin: { [weak self] choice in self?.record(choice) ?? false },
            returnToCard: { [weak self] surface in
                // Closing the picker took the popover away; the panel is where it was.
                if surface == .popover { self?.showMeetingsTab?() }
            }
        )
        meetings.screenRecordingIsRunning = { [weak self] in self?.phase.showsStopControl ?? false }
        meetings.beforeRecordingEnds = { [weak self] session in
            await self?.finishRecording(belongingTo: session.meeting.id)
        }
    }
}
