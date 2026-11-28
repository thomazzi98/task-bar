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

    /// Entries whose details were filled in by the snapshot renderer and must not be read from disk.
    @ObservationIgnored fileprivate var previewIDs: Set<String> = []

    func takeTitleFocusRequest() -> Bool {
        defer { wantsTitleFocus = false }
        return wantsTitleFocus
    }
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

    // MARK: Search

    /// Every saved meeting, as global search sees it.
    var searchDocuments: [MeetingSearchDocument] {
        guard isAvailable else { return [] }
        return history.map(MeetingSearchDocument.init(entry:))
    }

    /// The history narrowed to what `query` matches: title, the other side or the summary preview.
    func history(matching query: String) -> [MeetingEntry] {
        let terms = Search.terms(in: query)
        guard !terms.isEmpty else { return history }
        return history.filter { MeetingSearchDocument(entry: $0).matches(query) }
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

    /// The summary as it is being written, for the meeting that is being summarised now: the live
    /// one that just ended, or one the user asked to summarise from its detail.
    func streamingSummary(for entry: MeetingEntry) -> String? {
        if phase == .summarizing, finishedEntry?.id == entry.id { return summaryText }
        return streamingSummaries[entry.id]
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
        guard isAvailable, !trimmed.isEmpty, !busyEntries.contains(entry.id) else { return }

        let itemID = UUID().uuidString
        library.afterwards[entry.id, default: []].append(
            MeetingQAItem(id: itemID, askedAt: nil, title: "Question", question: trimmed, state: .thinking)
        )
        Task {
            let publisher = ThrottledPublisher<String> { [weak self] text in
                self?.updateAfterwards(entry.id, itemID) {
                    $0.text = text
                    $0.state = .streaming
                }
            }
            do {
                let answer = try await askAbout(entry, question: trimmed) { publisher.submit($0) }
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
        entry.meeting.summary?.taskID.flatMap { TaskTree.find($0, in: tasks.tasks) }
    }

    func exportedNote(for entry: MeetingEntry, in notes: NotesViewModel) -> Note? {
        entry.meeting.summary?.noteID.flatMap { notes.note(withID: $0) }
    }

    /// Adds one parent task for the meeting with the chosen items as its children, once.
    func addActionItemsToTasks(_ entry: MeetingEntry, items: [MeetingActionItem], tasks: TasksViewModel) {
        guard !items.isEmpty, exportedTask(for: entry, in: tasks) == nil else { return }
        let task = MeetingExport.task(for: entry.meeting, items: items)
        tasks.insert(task)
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
        selectMeeting(nil)
        refreshHistory()
    }

    // MARK: Preview

    /// Gives a sample meeting its detail, without a folder to read it from. Used only by the
    /// snapshot renderer.
    func applyPreviewDetail(_ detail: MeetingDetail, for entry: MeetingEntry) {
        library.details[entry.id] = detail
        library.previewIDs.insert(entry.id)
    }

    /// Sets which screen of the tab is open. Used only by the snapshot renderer.
    func applyPreviewNavigation(liveDetail: Bool = false, presets: Bool = false, editing: UUID? = nil) {
        library.isShowingLiveDetail = liveDetail
        library.isShowingPresets = presets
        library.editingPresetID = editing
    }
}

/// The copies of files that presets keep, under the app's support folder: `Meeting Presets/<id>/<name>`.
enum MeetingPresetFiles {
    private static let folderName = "Meeting Presets"

    static func store(_ url: URL, presetID: UUID, supportDirectory: URL) throws -> PresetFile {
        let fileManager = FileManager.default
        let directory = directory(for: presetID, supportDirectory: supportDirectory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        var name = url.lastPathComponent
        var target = directory.appendingPathComponent(name)
        var attempt = 2
        while fileManager.fileExists(atPath: target.path) {
            let base = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            name = ext.isEmpty ? "\(base) \(attempt)" : "\(base) \(attempt).\(ext)"
            target = directory.appendingPathComponent(name)
            attempt += 1
        }
        try fileManager.copyItem(at: url, to: target)
        return PresetFile(name: url.lastPathComponent, storedPath: "\(folderName)/\(presetID.uuidString)/\(name)")
    }

    static func remove(_ file: PresetFile, supportDirectory: URL) {
        // Only inside the presets' own folder: the path comes from a file anyone can edit.
        let url = supportDirectory.appendingPathComponent(file.storedPath).standardizedFileURL
        let root = supportDirectory.appendingPathComponent(folderName, isDirectory: true).standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func removeAll(of presetID: UUID, supportDirectory: URL) {
        try? FileManager.default.removeItem(at: directory(for: presetID, supportDirectory: supportDirectory))
    }

    private static func directory(for presetID: UUID, supportDirectory: URL) -> URL {
        supportDirectory
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(presetID.uuidString, isDirectory: true)
    }
}
