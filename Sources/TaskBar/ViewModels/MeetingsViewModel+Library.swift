import AppKit
import Observation
import TaskBarCore

/// What the Meetings tab remembers besides the live meeting: which screen of it is open, what the
/// saved meetings' folders contained when last read, and the questions asked from the detail.
///
/// A separate object, so `MeetingsViewModel` itself gains one line instead of a dozen. Views reach
/// it through the view model's own properties and intents, which are in
/// `MeetingsViewModel+Library.swift`; only those write here.
@MainActor
@Observable
final class MeetingLibraryState {
    /// What each saved meeting's screen shows, read from its folder, by entry id.
    fileprivate(set) var details: [String: MeetingDetail] = [:]
    /// Questions asked from a detail screen during this run, by entry id, oldest first.
    fileprivate(set) var afterwards: [String: [MeetingQAItem]] = [:]
    fileprivate(set) var isShowingPresets = false
    /// The preset being edited. For a new one, an id no saved preset has yet.
    fileprivate(set) var editingPresetID: UUID?
    fileprivate(set) var isShowingLiveDetail = false
    /// ⌘N asked for the title of the next meeting, and its field was not on screen yet.
    fileprivate(set) var wantsTitleFocus = false
    /// The start card shows the other party, context and files, not just title and language.
    fileprivate(set) var isSetupExpanded = false
    /// The segment a detail screen opens on, when something other than the Summary is wanted.
    fileprivate(set) var openingSegment: MeetingDetailSegment?
    /// A search result that was clicked: the meeting's screen opens on its transcript, at the line
    /// that matched. Taken once, by the screen it was meant for (`takeSearchOpening(for:)`).
    fileprivate(set) var searchOpening: SearchOpening?
    /// A detail screen opens with its action items list to pick from. Only the snapshots ask for it.
    fileprivate(set) var opensItemChooser = false
    /// What was exported during this run, by entry id, until `meeting.json` has been read again. A
    /// second click in that moment must not make a second task or note.
    fileprivate(set) var exportedTasks: [String: UUID] = [:]
    fileprivate(set) var exportedNotes: [String: UUID] = [:]

    /// Entries whose details were filled in by the snapshot renderer and must not be read from disk.
    @ObservationIgnored fileprivate var previewIDs: Set<String> = []

    func takeTitleFocusRequest() -> Bool {
        defer { wantsTitleFocus = false }
        return wantsTitleFocus
    }
}

/// The parts of a saved meeting's screen.
enum MeetingDetailSegment: Hashable {
    case summary, transcript, questions
}

/// Where a clicked search result takes a meeting's screen: to its transcript, at `time` when the
/// matched line has one.
struct SearchOpening: Equatable {
    var meetingID: String
    var time: TimeInterval?
}

extension MeetingSearchDocument {
    init(entry: MeetingEntry) {
        self.init(
            id: entry.id,
            title: entry.meeting.displayTitle,
            otherParty: entry.meeting.otherPartyName ?? "",
            preview: entry.meeting.summary?.preview ?? ""
        )
    }
}

extension MeetingsViewModel {
    // MARK: Navigation

    var isShowingPresets: Bool { library.isShowingPresets }
    var editingPresetID: UUID? { library.editingPresetID }

    /// The live meeting's own screen (transcript and questions), opened from its card.
    var isShowingLiveDetail: Bool { library.isShowingLiveDetail && phase.isLive }

    func showLiveDetail() {
        library.isShowingLiveDetail = true
    }

    /// The tab is at its list, where a meeting being recorded has a card of its own and the strip
    /// that says the same thing would only say it twice.
    var isShowingHome: Bool {
        !isShowingPresets && !isShowingLiveDetail && selectedMeeting == nil
    }

    /// Opens a meeting from a search result. A match in its transcript opens the Transcript at the
    /// line that matched; one in the summary, or in the title only, opens the Summary as before.
    func openMeeting(_ id: String, matching match: MeetingContentMatch?) {
        library.searchOpening = match?.source == .transcript ? SearchOpening(meetingID: id, time: match?.time) : nil
        selectMeeting(id)
    }

    /// What a search result asked of `id`'s screen, once: that screen calls it as it appears.
    func takeSearchOpening(for id: String) -> SearchOpening? {
        guard let opening = library.searchOpening, opening.meetingID == id else { return nil }
        library.searchOpening = nil
        return opening
    }

    var isSetupExpanded: Bool { library.isSetupExpanded }

    func setSetupExpanded(_ expanded: Bool) {
        library.isSetupExpanded = expanded
    }

    /// Opens the preset list in the Meetings tab, from Settings or from the setup form.
    func managePresets() {
        library.isShowingPresets = true
        library.editingPresetID = nil
        selectMeeting(nil)
        appState.select(.meetings)
    }

    func editPreset(_ id: UUID) {
        library.editingPresetID = id
    }

    func newPreset() {
        library.editingPresetID = UUID()
    }

    /// Back to the tab's own list, from whatever screen is open. Used by ⌘N, which wants the start
    /// card in front of the user.
    func showHome(focusingTitle: Bool = false) {
        library.isShowingPresets = false
        library.editingPresetID = nil
        library.isShowingLiveDetail = false
        selectMeeting(nil)
        library.wantsTitleFocus = focusingTitle
    }

    /// Escape: one screen back. False when the tab is already at its list, so the popover closes.
    func stepBack() -> Bool {
        if library.editingPresetID != nil {
            library.editingPresetID = nil
        } else if library.isShowingPresets {
            library.isShowingPresets = false
        } else if library.isShowingLiveDetail {
            library.isShowingLiveDetail = false
        } else if selectedMeetingID != nil {
            selectMeeting(nil)
        } else {
            return false
        }
        return true
    }

    // MARK: Recovery

    /// Looks once, when the app starts, for meetings the last run left half way, and marks them. If
    /// one was recording, the menu bar icon says so and the tab shows it first with its `Summarize
    /// now`. Nothing here asks for a permission, and it is not done again while the app is idle.
    func recoverInterruptedMeetings() {
        guard isAvailable, !isPreview else { return }
        let store = store
        // Not the meeting being recorded, nor one whose summary is being written: the launch pass
        // normally finds neither, and must never mark a meeting that something is working on.
        let working = Set([session?.folder.name].compactMap { $0 }).union(busyEntries)
        Task {
            let found = await Task.detached(priority: .utility) { store.recoverUnfinishedMeetings(except: working) }.value
            guard !found.isEmpty else { return }
            recoveredMeetingIDs = found
            refreshHistory()
        }
    }

    /// The meetings found interrupted at launch that have not been summarised, in the order the
    /// history lists them: what the tab shows above everything else.
    var recoveredEntries: [MeetingEntry] {
        history.filter { recoveredMeetingIDs.contains($0.id) && $0.meeting.state == .interrupted && $0.meeting.summary == nil }
    }

    // MARK: Search

    /// Every saved meeting, as global search sees it.
    var searchDocuments: [MeetingSearchDocument] {
        guard isAvailable else { return [] }
        return history.map(MeetingSearchDocument.init(entry:))
    }

    /// Where `query` is found in the summaries and transcripts of `entries`, by entry id. The files
    /// are read off the main actor, and only while someone is searching. Cancelling the task that
    /// awaits this (the next keystroke does) stops the scan between meetings, so typing ten letters
    /// does not leave ten scans of the whole history running over one another.
    func contentMatches(for query: String, in entries: [MeetingEntry]) async -> [String: MeetingContentMatch] {
        let prepared = MeetingTextQuery(query)
        guard !prepared.isEmpty, !isPreview else { return [:] }
        let folders = entries.map { (id: $0.id, folder: $0.folder) }
        // A detached task is not cancelled with the one that awaits it, so the cancellation is
        // handed on by hand.
        let scan = Task.detached(priority: .utility) { MeetingTextSearch.scan(folders, for: prepared) }
        return await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
    }

    // MARK: Detail

    func detail(for entry: MeetingEntry) -> MeetingDetail? {
        library.details[entry.id]
    }

    /// Reads the meeting's folder for its detail screen, off the main thread.
    func loadDetail(for entry: MeetingEntry) async {
        guard !library.previewIDs.contains(entry.id) else { return }
        let folder = entry.folder
        let meeting = entry.meeting
        let detail = await Task.detached(priority: .userInitiated) {
            MeetingDetail.load(folder: folder, meeting: meeting)
        }.value
        guard !Task.isCancelled else { return }
        library.details[entry.id] = detail
    }

    /// The summary as it is being written, for a meeting being summarised now: one that just ended,
    /// or one the user asked to summarise from its detail.
    func streamingSummary(for entry: MeetingEntry) -> String? {
        streamingSummaries[entry.id]
    }

    /// The questions of a saved meeting: those in its `assistant.md`, then the ones asked from its
    /// detail during this run that the file does not hold (yet).
    func answers(for entry: MeetingEntry) -> [MeetingQAItem] {
        let saved = library.details[entry.id]?.answers ?? []
        let recent = (library.afterwards[entry.id] ?? []).filter { item in
            item.isInFlight || !saved.contains { $0.question == item.question && $0.text == item.text }
        }
        return saved + recent
    }

    /// Asks a question about a saved meeting. The answer streams into a card of the Q&A list.
    func askAfterwards(_ entry: MeetingEntry, question: String) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        askAfterwards(entry, action: .question(trimmed), title: "Question", question: trimmed)
    }

    /// The three things worth asking of a meeting that has just ended, offered as chips above the
    /// question field: each is a request the prompt layer already knows.
    enum FollowUp: CaseIterable {
        case followUpEmail, commitments, openQuestions

        var label: String {
            switch self {
            case .followUpEmail: "Draft the follow-up email"
            case .commitments: "What did I commit to?"
            case .openQuestions: "What is still open?"
            }
        }

        /// What is sent. The email and the commitments have requests of their own; the open questions
        /// are asked in words.
        var action: MeetingAction {
            switch self {
            case .followUpEmail: .followUpEmail
            case .commitments: .actionItemsSoFar
            case .openQuestions: .question("List the open questions: what was asked and not answered, or left to be checked. A few short bullets, no preamble.")
            }
        }

        var title: String {
            switch self {
            case .followUpEmail: "Follow-up email"
            case .commitments: "Commitments"
            case .openQuestions: "Open questions"
            }
        }
    }

    func askAfterwards(_ entry: MeetingEntry, followUp: FollowUp) {
        askAfterwards(entry, action: followUp.action, title: followUp.title, question: followUp.label)
    }

    private func askAfterwards(_ entry: MeetingEntry, action: MeetingAction, title: String, question: String) {
        guard isAvailable, !busyEntries.contains(entry.id) else { return }

        let itemID = UUID().uuidString
        library.afterwards[entry.id, default: []].append(
            MeetingQAItem(id: itemID, askedAt: nil, title: title, question: question, state: .thinking)
        )
        Task {
            // The task already holds `self` until the answer is in, so the publisher may too.
            let publisher = ThrottledPublisher<String> { text in
                self.updateAfterwards(entry.id, itemID) {
                    $0.text = text
                    $0.state = .streaming
                }
            }
            do {
                let answer = try await askAbout(entry, action: action, question: question) { publisher.submit($0) }
                publisher.flush()
                updateAfterwards(entry.id, itemID) {
                    $0.text = answer
                    $0.state = .done
                }
            } catch {
                publisher.flush()
                updateAfterwards(entry.id, itemID) { $0.state = .failed(MeetingSession.message(for: error)) }
            }
            // The session may have written the exchange to `assistant.md`, and has spent tokens.
            await loadDetail(for: entry)
            refreshHistory()
        }
    }

    /// Gives the other side of a saved meeting another name, in its document and in `transcript.md`.
    /// The summary was written with the old one, which the screen offers to write again. Returns
    /// whether it happened, so the screen only says so when it did: while a summary is being written
    /// the document is not ours to change.
    @discardableResult
    func renameOtherSide(_ entry: MeetingEntry, to name: String) -> Bool {
        guard isAvailable else { return false }
        guard !busyEntries.contains(entry.id) else {
            showToast(streamingSummaries[entry.id] != nil
                ? "Wait for the summary to finish, then rename."
                : "Wait for the answer to finish, then rename.")
            return false
        }
        let store = store
        do {
            try MeetingRename.renameOtherParty(to: name, folder: entry.folder, store: store)
            Task { await store.refreshIndex() }
        } catch {
            showToast("Could not rename the other side")
            return false
        }
        refreshHistory()
        return true
    }

    private func updateAfterwards(_ entryID: String, _ itemID: String, _ change: (inout MeetingQAItem) -> Void) {
        guard var items = library.afterwards[entryID], let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        change(&items[index])
        library.afterwards[entryID] = items
    }

    // MARK: Copying

    func copySummary(_ entry: MeetingEntry) {
        guard let document = library.details[entry.id]?.summaryDocument
            ?? (try? String(contentsOf: entry.folder.summaryFile, encoding: .utf8))
        else { return }
        Opener.copyToPasteboard(document)
        showToast("Summary copied")
    }

    func copyTranscript(_ entry: MeetingEntry) {
        guard let text = try? String(contentsOf: entry.folder.transcriptFile, encoding: .utf8), !text.isEmpty else {
            showToast("This meeting has no transcript")
            return
        }
        Opener.copyToPasteboard(text)
        showToast("Transcript copied")
    }

    // MARK: Exports

    /// The task made from this meeting's action items, while it still exists. Deleting it in Tasks
    /// makes the export available again.
    func exportedTask(for entry: MeetingEntry, in tasks: TasksViewModel) -> TaskItem? {
        (entry.meeting.summary?.taskID ?? library.exportedTasks[entry.id]).flatMap { TaskTree.find($0, in: tasks.tasks) }
    }

    func exportedNote(for entry: MeetingEntry, in notes: NotesViewModel) -> Note? {
        (entry.meeting.summary?.noteID ?? library.exportedNotes[entry.id]).flatMap { notes.note(withID: $0) }
    }

    /// Adds one parent task for the meeting with the chosen items as its children, once.
    func addActionItemsToTasks(_ entry: MeetingEntry, items: [MeetingActionItem], tasks: TasksViewModel) {
        guard !items.isEmpty, exportedTask(for: entry, in: tasks) == nil else { return }
        let task = MeetingExport.task(for: entry.meeting, items: items)
        tasks.insert(task)
        library.exportedTasks[entry.id] = task.id
        remember(entry) { $0.taskID = task.id }
        showToast(items.count == 1 ? "Added 1 action item to Tasks" : "Added \(items.count) action items to Tasks")
    }

    func showInTasks(_ entry: MeetingEntry, tasks: TasksViewModel) {
        guard let task = exportedTask(for: entry, in: tasks) else { return }
        tasks.open(task.id)
        appState.select(.tasks)
    }

    /// Saves the summary as one note, once.
    func saveSummaryAsNote(_ entry: MeetingEntry, notes: NotesViewModel) {
        guard exportedNote(for: entry, in: notes) == nil else { return }
        guard let document = library.details[entry.id]?.summaryDocument
            ?? (try? String(contentsOf: entry.folder.summaryFile, encoding: .utf8))
        else { return }
        let note = MeetingExport.note(for: entry.meeting, summaryDocument: document)
        notes.insert(note)
        library.exportedNotes[entry.id] = note.id
        remember(entry) { $0.noteID = note.id }
        showToast("Summary saved as a note")
    }

    func showInNotes(_ entry: MeetingEntry, notes: NotesViewModel) {
        guard let note = exportedNote(for: entry, in: notes) else { return }
        notes.open(note.id)
        appState.select(.notes)
    }

    /// Writes what an export created into the meeting's own record, from the document on disk
    /// rather than from `entry`, which may be older than a summary written a moment ago.
    private func remember(_ entry: MeetingEntry, _ change: (inout MeetingSummaryInfo) -> Void) {
        let store = MeetingStore(root: meetingsRoot)
        guard var meeting = store.load(entry.folder), var summary = meeting.summary else { return }
        change(&summary)
        meeting.summary = summary
        do { try store.save(meeting, in: entry.folder) } catch {
            showToast("Could not remember the export")
        }
        refreshHistory()
    }

    // MARK: Presets

    /// Deletes a preset and the copies of the files it kept.
    func removePreset(_ id: UUID) {
        deletePreset(id)
        MeetingPresetFiles.removeAll(of: id, supportDirectory: paths.supportDirectory)
        if library.editingPresetID == id { library.editingPresetID = nil }
    }

    /// Copies files into the app's support folder, so a preset keeps working when the originals move.
    func storePresetFiles(_ urls: [URL], for presetID: UUID) -> [PresetFile] {
        urls.compactMap { url in
            do {
                return try MeetingPresetFiles.store(url, presetID: presetID, supportDirectory: paths.supportDirectory)
            } catch {
                showToast("Could not add \(url.lastPathComponent)")
                return nil
            }
        }
    }

    func removePresetFile(_ file: PresetFile) {
        MeetingPresetFiles.remove(file, supportDirectory: paths.supportDirectory)
    }

    // MARK: Folder

    /// Settings changed where meetings are saved: the history is read again from there. Meetings
    /// already saved stay where they are.
    func meetingsFolderChanged() {
        library.details = [:]
        library.exportedTasks = [:]
        library.exportedNotes = [:]
        selectMeeting(nil)
        refreshHistory()
        meetingsFolderDidChange?(meetingsRoot)
    }

    // MARK: Preview

    /// Gives a sample meeting its detail, without a folder to read it from. Used only by the
    /// snapshot renderer.
    func applyPreviewDetail(_ detail: MeetingDetail, for entry: MeetingEntry) {
        library.details[entry.id] = detail
        library.previewIDs.insert(entry.id)
    }

    /// Sets which screen of the tab is open. Used only by the snapshot renderer.
    func applyPreviewNavigation(
        liveDetail: Bool = false,
        presets: Bool = false,
        editing: UUID? = nil,
        setupExpanded: Bool = false,
        segment: MeetingDetailSegment? = nil,
        choosingItems: Bool = false
    ) {
        library.isShowingLiveDetail = liveDetail
        library.isShowingPresets = presets
        library.editingPresetID = editing
        library.isSetupExpanded = setupExpanded
        library.openingSegment = segment
        library.opensItemChooser = choosingItems
    }
}
