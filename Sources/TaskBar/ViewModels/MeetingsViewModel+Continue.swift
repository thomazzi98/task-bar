import Observation
import TaskBarCore

/// Starting a meeting that carries on from an earlier one: what the setup offers to continue, how a
/// finished meeting prepares its successor, and the links between the two in the detail screen.
extension MeetingsViewModel {
    /// How many past meetings the "Continues from" menu lists.
    static let continuableLimit = 12

    /// The past meetings a new one can continue, newest first: recorded, finished, and with
    /// something to carry over (a summary or a transcript).
    var continuableMeetings: [MeetingEntry] {
        history.filter(canContinue).prefix(Self.continuableLimit).map { $0 }
    }

    /// Whether `entry` has something to carry on from: it is finished, and has a summary or words.
    /// A meeting still being recorded or summarised does not.
    func canContinue(_ entry: MeetingEntry) -> Bool {
        let finished: Set<MeetingState> = [.ended, .summarized, .interrupted]
        let meeting = entry.meeting
        return finished.contains(meeting.state) && (meeting.summary != nil || meeting.transcript.words > 0)
    }

    /// The saved meeting a reference points at. The id decides; the folder name is only what the
    /// reference remembers.
    func entry(for reference: MeetingReference) -> MeetingEntry? {
        history.first { $0.meeting.id == reference.id }
    }

    /// The meetings saved later that continue this one, found by looking at the others' documents.
    func continuations(of entry: MeetingEntry) -> [MeetingEntry] {
        let later = Set(MeetingContinuation.continuations(of: entry.meeting.id, in: history.map(\.meeting)).map(\.id))
        return history.filter { later.contains($0.meeting.id) }
    }

    /// Prepares the next meeting as the continuation of `entry`: the same preset, language, other
    /// party and models, a title that says so, and the link. Then shows the setup.
    func continueMeeting(_ entry: MeetingEntry) {
        guard isAvailable else { return }
        guard phase.canStart else {
            showToast("Finish the current meeting first")
            return
        }
        let meeting = entry.meeting
        draft = MeetingDraft(
            title: MeetingContinuation.title(continuing: meeting.title),
            presetID: presets.contains { $0.id == meeting.preset?.id } ? meeting.preset?.id : nil,
            language: meeting.spokenLanguage,
            otherParty: meeting.otherPartyName ?? "",
            model: meeting.agent.chosenModel(default: settings.meetingLiveModel),
            summaryModel: meeting.agent.chosenSummaryModel(default: settings.meetingSummaryModel),
            continuesFrom: MeetingContinuation.reference(to: meeting, folderName: entry.folder.name)
        )
        showHome(focusingTitle: true)
        appState.select(.meetings)
    }

    /// The "Continues from" menu: a meeting, or nothing. A title nobody wrote yet follows the choice.
    func setContinuation(_ entry: MeetingEntry?) {
        guard let entry else {
            draft.continuesFrom = nil
            return
        }
        draft.continuesFrom = MeetingContinuation.reference(to: entry.meeting, folderName: entry.folder.name)
        if draft.title.isEmpty || draft.title.hasPrefix(DraftTitle.placeholderPrefix) {
            draft.title = MeetingContinuation.title(continuing: entry.meeting.title)
        }
    }

    /// Opens the meeting a link in a detail screen names, when it is still saved.
    func openMeeting(_ reference: MeetingReference) {
        guard let target = entry(for: reference) else {
            showToast("That meeting is no longer saved")
            return
        }
        selectMeeting(target.id)
    }

    /// The earlier meeting on disk for a draft that continues one, or nil when it has since been
    /// deleted, in which case the meeting simply starts without it.
    func continuation(for draft: MeetingDraft) -> MeetingContinuationSource? {
        guard let reference = draft.continuesFrom else { return nil }
        if let entry = entry(for: reference) {
            return MeetingContinuationSource(folder: entry.folder, meeting: entry.meeting)
        }
        let folder = MeetingFolder(url: meetingsRoot.appendingPathComponent(reference.folderName, isDirectory: true))
        return store.load(folder).map { MeetingContinuationSource(folder: folder, meeting: $0) }
    }
}
