import SwiftUI
import TaskBarCore

/// One saved meeting: its summary, its transcript and the questions asked, with everything that can
/// be done with them. The screen reads the meeting's folder (`MeetingDetail`); nothing here needs a
/// running session until a question is asked.
struct MeetingDetailView: View {
    let entry: MeetingEntry

    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(ScreenRecordingViewModel.self) private var screenRecording
    @Environment(TasksViewModel.self) private var tasks
    @Environment(NotesViewModel.self) private var notes
    @Environment(TextAssistant.self) private var assistant
    @State private var title: String
    @State private var segment = MeetingDetailSegment.summary
    @State private var isChoosingItems = false
    @State private var chosenItems: Set<Int> = []
    @State private var question = ""
    /// The turn a `[12:34]` link took the person to, highlighted for a moment.
    @State private var highlightedTurnID: String?
    @State private var pendingJump: TimeInterval?
    /// "Rename the other side…" is open, and what has been typed.
    @State private var isRenamingOtherSide = false
    @State private var otherSideName = ""
    /// The name the other side was just given, while the summary still says the old one.
    @State private var renamedOtherSide: String?
    @FocusState private var titleIsFocused: Bool
    @FocusState private var questionIsFocused: Bool

    init(entry: MeetingEntry) {
        self.entry = entry
        _title = State(initialValue: entry.meeting.title)
    }

    private var detail: MeetingDetail? { meetings.detail(for: entry) }

    var body: some View {
        VStack(spacing: 0) {
            BackBar(title: "Meetings", onBack: { meetings.selectMeeting(nil) }) {
                HStack(spacing: 4) {
                    PillButton(title: "Open in Claude Code", symbol: "terminal", isProminent: true) {
                        meetings.openInClaudeCode(entry)
                    }
                    .help("Continue this meeting's conversation in Terminal")
                    // Beside a button that opens a terminal, a copy icon read as copying its command. It
                    // copies the summary, which is what people want to paste; the command that resumes
                    // the session in any terminal is in the `...` menu.
                    Button {
                        meetings.copySummary(entry)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(detail?.summary == nil)
                    .help("Copy the summary")
                    .accessibilityLabel("Copy summary")
                    Button {
                        meetings.continueMeeting(entry)
                    } label: {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canContinue)
                    .help("Continue in a new meeting")
                    .accessibilityLabel("Continue in a new meeting")
                    ConfirmButton(
                        symbol: "trash",
                        confirmTitle: "Delete",
                        help: ScreenRecordingLabels.deleteMeetingHelp(screenRecordings: screenRecordingCount)
                    ) {
                        meetings.deleteMeeting(entry)
                    }
                    // A summary or an answer still being written would recreate the folder.
                    .disabled(isWritingSummary)
                    moreMenu
                }
            }

            header
            SegmentedControl(
                options: [
                    (value: MeetingDetailSegment.summary, label: "Summary"),
                    (value: .transcript, label: "Transcript"),
                    (value: .questions, label: "Q&A")
                ],
                selection: $segment
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Design.gutter)
            .padding(.bottom, 8)
            Divider().opacity(0.6)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        content
                            .padding(.horizontal, Design.gutter)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(height: 1).id("end")
                    }
                }
                // A `[12:34]` in the summary or an answer, or a search result, opens the transcript at that
                // moment. The meeting may still be loading when it is asked, so it waits for it.
                .task(id: JumpRequest(time: pendingJump, isReady: detail != nil)) {
                    guard let seconds = pendingJump, let turn = detail?.turns.last(where: { $0.start <= seconds }) ?? detail?.turns.first
                    else { return }
                    // The transcript has to be on screen before there is a row to scroll to.
                    try? await Task.sleep(for: .milliseconds(80))
                    proxy.scrollTo(turn.id, anchor: .top)
                    highlightedTurnID = turn.id
                    try? await Task.sleep(for: .seconds(2.5))
                    highlightedTurnID = nil
                    pendingJump = nil
                }
                .onChange(of: meetings.answers(for: entry).count) {
                    if segment == .questions { proxy.scrollTo("end", anchor: .bottom) }
                }
                // The list sits below the summary: bring it into view when it opens.
                .onChange(of: isChoosingItems) {
                    if isChoosingItems { proxy.scrollTo("item-chooser", anchor: .top) }
                }
            }

            askBar
        }
        .environment(\.jumpToTranscript) { seconds in
            segment = .transcript
            pendingJump = seconds
        }
        .task(id: entry.meeting) { await meetings.loadDetail(for: entry) }
        .onAppear {
            if let opening = meetings.library.openingSegment { segment = opening }
            if meetings.library.opensItemChooser { beginChoosingItems() }
            consumeSearchOpening()
        }
        // The same meeting asked for again while it is open, by another search.
        .onChange(of: meetings.library.searchOpening) { consumeSearchOpening() }
    }

    /// A search result opened this meeting: on its transcript, at the line that matched.
    private func consumeSearchOpening() {
        guard let opening = meetings.takeSearchOpening(for: entry.id) else { return }
        segment = .transcript
        pendingJump = opening.time
    }

    /// What the scroll to a moment of the transcript waits on: the moment, and the transcript being there.
    private struct JumpRequest: Equatable {
        var time: TimeInterval?
        var isReady: Bool
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Untitled meeting", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .semibold))
                .focused($titleIsFocused)
                .voiceInput(targetID: titleTargetID, text: $title, onSubmit: commitTitle)
                .onChange(of: titleIsFocused) { _, isFocused in
                    if !isFocused { commitTitle() }
                }
                .commitsDictation(targetID: titleTargetID, text: title, isFocused: titleIsFocused, commit: commitTitle)
            VoiceInputStatus(targetID: titleTargetID, text: $title)
            Text(MeetingHistory.headerLine(for: entry.meeting))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .help(usageHelp)
            continuationLinks
            screenRecordingRows
            if isRenamingOtherSide { renameOtherSideCard }
            if let name = renamedOtherSide, detail?.summary != nil, !isWritingSummary {
                HStack(spacing: 8) {
                    Text("The summary still calls the other side by the old name.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    PillButton(title: "Regenerate summary", symbol: "sparkles") {
                        renamedOtherSide = nil
                        regenerate()
                    }
                    .help("Write the summary again with “\(name)”")
                    IconButton(symbol: "xmark", help: "Not now") { renamedOtherSide = nil }
                }
                .meetingCard()
            }
            if entry.meeting.state == .interrupted {
                NoticeBanner(
                    text: "Interrupted at \(MeetingHistory.clock(MeetingHistory.interruptedAt(entry.meeting))). Everything said until then is saved.",
                    symbol: "exclamationmark.triangle.fill"
                )
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, Design.gutter)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    /// How many screen recordings go to the Trash with the meeting: the document's, or the files
    /// found in its folder once they have been read.
    private var screenRecordingCount: Int {
        detail?.screenRecordings.count ?? entry.meeting.screenRecordings.count
    }

    /// The screen recordings made during the meeting, each with Open and Show in Finder.
    @ViewBuilder
    private var screenRecordingRows: some View {
        let recordings = detail?.screenRecordings ?? []
        if !recordings.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(recordings) { recording in
                    MeetingScreenRecordingRow(item: recording)
                }
            }
            .padding(.top, 2)
        }
    }

    /// "Continued from <title>" on a meeting that carries on from another, and "Continued in <title>"
    /// on one that was carried on. The first is in this meeting's document; the second is found by
    /// looking at the other meetings', so the older one is never written to.
    @ViewBuilder
    private var continuationLinks: some View {
        let later = meetings.continuations(of: entry)
        if entry.meeting.continuesFrom != nil || !later.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                if let earlier = entry.meeting.continuesFrom {
                    continuationLink("Continued from", title: earlier.title, isAvailable: meetings.entry(for: earlier) != nil) {
                        meetings.openMeeting(earlier)
                    }
                }
                ForEach(later.prefix(3)) { next in
                    continuationLink("Continued in", title: next.meeting.displayTitle, isAvailable: true) {
                        meetings.selectMeeting(next.id)
                    }
                }
            }
        }
    }

    private func continuationLink(
        _ prefix: String,
        title: String,
        isAvailable: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.turn.down.right").font(.system(size: 9, weight: .semibold))
            Text(prefix).foregroundStyle(.secondary)
            Button(action: action) {
                Text(title).lineLimit(1).truncationMode(.tail)
            }
            .buttonStyle(.plain)
            .foregroundStyle(isAvailable ? Color.accentColor : Color.secondary)
            .disabled(!isAvailable)
            .help(isAvailable ? "Open this meeting" : "This meeting is no longer saved")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    /// The field for the other side's new name, under the header.
    private var renameOtherSideCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Name of the other side", text: $otherSideName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .voiceInput(targetID: "meeting-other-side-\(entry.id)", text: $otherSideName, onSubmit: commitOtherSide)
                    .accessibilityLabel("Name of the other side")
                // What is being dictated is in the name before it is saved.
                PillButton(title: "Rename", isProminent: true) { assistant.afterDictation(commitOtherSide) }
                PillButton(title: "Cancel", tint: .secondary) { isRenamingOtherSide = false }
            }
            .meetingFieldBox()
            VoiceInputStatus(targetID: "meeting-other-side-\(entry.id)", text: $otherSideName)
        }
    }

    private func commitOtherSide() {
        let name = otherSideName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != (entry.meeting.otherPartyName ?? "") else {
            isRenamingOtherSide = false
            return
        }
        // Only a rename that happened is announced and closes the editor; one that was refused
        // (a summary is being written) leaves the field as it was, next to the toast that says why.
        guard meetings.renameOtherSide(entry, to: name) else { return }
        isRenamingOtherSide = false
        renamedOtherSide = name.isEmpty ? "Them" : name
    }

    private var titleTargetID: String { "meeting-title-\(entry.id)" }

    private func commitTitle() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // An emptied field keeps the last real title rather than saving a blank one.
        if trimmed.isEmpty {
            title = entry.meeting.title
        } else if trimmed != entry.meeting.title {
            meetings.renameMeeting(entry, to: trimmed)
        }
    }

    private var usageHelp: String {
        let usage = entry.meeting.usage
        guard let tokens = MeetingHistory.tokenText(for: usage) else { return "Claude has not been used for this meeting" }
        let cost = usage.costUSD > 0 ? ", about \(Formatting.money(usage.costUSD))" : ""
        return "\(tokens) processed by Claude\(cost): \(Formatting.compact(usage.inputTokens)) in, \(Formatting.compact(usage.outputTokens)) out"
    }

    // MARK: Menu

    private var moreMenu: some View {
        let hasSummary = detail?.summary != nil
        let items = detail?.actionItems ?? []
        let exportedTask = meetings.exportedTask(for: entry, in: tasks)
        let exportedNote = meetings.exportedNote(for: entry, in: notes)
        return Menu {
            Button("Copy resume command") { meetings.copyResumeCommand(entry) }
                .disabled(entry.meeting.agent.sessionID == nil)
            Button("Show in Finder") { meetings.revealInFinder(entry) }
            Divider()
            Button("Copy transcript") { meetings.copyTranscript(entry) }
            Divider()
            if exportedTask != nil {
                Button("Show in Tasks") { meetings.showInTasks(entry, tasks: tasks) }
            } else {
                Button("Add action items to Tasks…") { beginChoosingItems() }.disabled(items.isEmpty)
            }
            if exportedNote != nil {
                Button("Show note") { meetings.showInNotes(entry, notes: notes) }
            } else {
                Button("Save summary as note") { meetings.saveSummaryAsNote(entry, notes: notes) }.disabled(!hasSummary)
            }
            Divider()
            Button("Rename the other side…") {
                otherSideName = entry.meeting.otherPartyName ?? ""
                isRenamingOtherSide = true
            }
            Button(hasSummary ? "Regenerate summary" : "Summarize now") { regenerate() }
                .disabled(isWritingSummary)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .plainMenu()
        .help("More")
        .accessibilityLabel("More actions")
    }

    private var canContinue: Bool {
        meetings.canContinue(entry) && meetings.phase.canStart
    }

    private var isWritingSummary: Bool {
        meetings.busyEntries.contains(entry.id) || meetings.streamingSummary(for: entry) != nil
    }

    private func regenerate() {
        segment = .summary
        meetings.summarizeNow(entry)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch segment {
        case .summary:
            summaryContent
        case .transcript:
            if let detail {
                VStack(alignment: .leading, spacing: 8) {
                    if let note = TranscriptEngineNote.text(for: entry.meeting.transcript) {
                        Text(note)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .help(TranscriptEngineNote.help(for: entry.meeting.transcript))
                    }
                    MeetingTranscriptList(
                        turns: detail.turns, names: detail.names, highlightedID: highlightedTurnID,
                        recordings: detail.screenRecordings,
                        onPlay: { moment, turn in
                            screenRecording.play(moment, among: detail.screenRecordings, line: turn.text)
                        }
                    )
                }
            } else {
                loading
            }
        case .questions:
            MeetingQAList(
                items: meetings.answers(for: entry),
                folder: entry.folder,
                emptyMessage: "Nothing was asked during this meeting. Ask about it below."
            )
        }
    }

    private var loading: some View {
        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var summaryContent: some View {
        if let streaming = meetings.streamingSummary(for: entry) {
            VStack(alignment: .leading, spacing: 8) {
                SummaryProgressLine(entry: entry)
                if !streaming.isEmpty {
                    MarkdownPreview(text: streaming, scrolls: false, insets: EdgeInsets())
                        .opensOnlyWebLinks()
                }
            }
        } else if let summary = detail?.summary {
            VStack(alignment: .leading, spacing: 12) {
                summaryBody(summary)
                exports
            }
        } else if detail == nil {
            loading
        } else {
            noSummary
        }
    }

    /// The summary, with its action items drawn as a list of their own: the owner, the due date in
    /// the person's own region, a link to the moment in the transcript, and `Add to Tasks` at the
    /// heading, where the items are.
    private func summaryBody(_ summary: String) -> some View {
        let layout = MeetingSummaryLayout.split(summary)
        let rest = [layout.leftover, layout.after].filter { !$0.isEmpty }.joined(separator: "\n\n")
        return VStack(alignment: .leading, spacing: 8) {
            if !layout.before.isEmpty {
                MarkdownPreview(text: layout.before, scrolls: false, insets: EdgeInsets(), linksTimecodes: true)
            }
            if let heading = layout.actionHeading {
                HStack(alignment: .firstTextBaseline) {
                    Text(heading).font(.system(size: 14.5, weight: .semibold))
                    Spacer(minLength: 6)
                    if meetings.exportedTask(for: entry, in: tasks) != nil {
                        PillButton(title: "Show in Tasks", symbol: "checklist", tint: .secondary) {
                            meetings.showInTasks(entry, tasks: tasks)
                        }
                    } else if !layout.items.isEmpty {
                        PillButton(title: "Add to Tasks", symbol: "checklist") { beginChoosingItems() }
                            .help("Make one task for this meeting with the items you pick under it")
                    }
                }
                .padding(.top, 5)
                ForEach(Array(layout.items.enumerated()), id: \.offset) { _, item in
                    ActionItemLine(item: item)
                }
            }
            if !rest.isEmpty {
                MarkdownPreview(text: rest, scrolls: false, insets: EdgeInsets(), linksTimecodes: true)
            }
        }
        .opensOnlyWebLinks()
    }

    private var noSummary: some View {
        let hasTranscript = !(detail?.turns.isEmpty ?? true)
        return VStack(spacing: 8) {
            Image(systemName: "text.alignleft")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.tertiary)
            Text("No summary yet")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text(hasTranscript
                ? "Claude can write one from the transcript."
                : "This meeting has no transcript to summarize.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            if hasTranscript {
                PillButton(title: "Summarize now", symbol: "sparkles", isProminent: true) { regenerate() }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
    }

    // MARK: Exports

    @ViewBuilder
    private var exports: some View {
        let items = detail?.actionItems ?? []
        if isChoosingItems, !items.isEmpty {
            ActionItemChooser(
                items: items,
                chosen: $chosenItems,
                onCancel: { isChoosingItems = false },
                onAdd: { selected in
                    meetings.addActionItemsToTasks(entry, items: selected, tasks: tasks)
                    isChoosingItems = false
                }
            )
            .id("item-chooser")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Divider().opacity(0.6)
                HStack(spacing: 6) {
                    if meetings.exportedNote(for: entry, in: notes) != nil {
                        PillButton(title: "Show note", symbol: "note.text", tint: .secondary) {
                            meetings.showInNotes(entry, notes: notes)
                        }
                    } else {
                        PillButton(title: "Save as note", symbol: "note.text", tint: .secondary) {
                            meetings.saveSummaryAsNote(entry, notes: notes)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func beginChoosingItems() {
        chosenItems = MeetingExport.defaultSelection(of: detail?.actionItems ?? [])
        segment = .summary
        isChoosingItems = true
    }

    // MARK: Ask

    /// Three quiet suggestions of what to ask once a meeting is over, each one tap.
    @ViewBuilder
    private var followUpChips: some View {
        if !(detail?.turns.isEmpty ?? true) {
            ViewThatFits(in: .horizontal) {
                chipRow
                ScrollView(.horizontal, showsIndicators: false) { chipRow }
            }
            .padding(.horizontal, Design.gutter)
            .padding(.top, 8)
        }
    }

    private var chipRow: some View {
        HStack(spacing: 5) {
            ForEach(MeetingsViewModel.FollowUp.allCases, id: \.label) { followUp in
                Button {
                    meetings.askAfterwards(entry, followUp: followUp)
                    segment = .questions
                } label: {
                    Text(followUp.label)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(meetings.busyEntries.contains(entry.id))
            }
        }
        .fixedSize()
    }

    private var askBar: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.6)
            followUpChips
            HStack(spacing: 7) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 11.5))
                    .foregroundStyle(questionIsFocused ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                TextField("Ask about this meeting…", text: $question)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($questionIsFocused)
                    .voiceInput(targetID: "meeting-question-\(entry.id)", text: $question, onSubmit: ask)
                if meetings.busyEntries.contains(entry.id) {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                } else {
                    // What is being dictated is in the question before it is sent.
                    Button { assistant.afterDictation(ask) } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(canAsk ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canAsk)
                    .help("Ask")
                    .accessibilityLabel("Ask")
                }
            }
            .meetingFieldBox()
            .padding(.horizontal, Design.gutter)
            .padding(.vertical, 8)
            VoiceInputStatus(
                targetID: "meeting-question-\(entry.id)", text: $question,
                horizontalPadding: Design.gutter, bottomPadding: 8
            )
        }
    }

    private var canAsk: Bool {
        !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !meetings.busyEntries.contains(entry.id)
    }

    private func ask() {
        guard canAsk else { return }
        meetings.askAfterwards(entry, question: question)
        question = ""
        segment = .questions
    }
}

/// The action items of a summary as a list to pick from, before they become tasks.
private struct ActionItemChooser: View {
    let items: [MeetingActionItem]
    @Binding var chosen: Set<Int>
    let onCancel: () -> Void
    let onAdd: ([MeetingActionItem]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text("ADD TO TASKS")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("One task for the meeting, with the items you pick under it. Yours are ticked.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    row(index: index, item: item)
                }
            }
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                PillButton(title: "Cancel", tint: .secondary, action: onCancel)
                PillButton(title: chosen.isEmpty ? "Add" : "Add \(chosen.count)", isProminent: true) {
                    onAdd(items.indices.filter(chosen.contains).map { items[$0] })
                }
                .disabled(chosen.isEmpty)
                .opacity(chosen.isEmpty ? 0.5 : 1)
            }
        }
        .meetingCard()
    }

    private func row(index: Int, item: MeetingActionItem) -> some View {
        let isOn = chosen.contains(index)
        return Button {
            if isOn { chosen.remove(index) } else { chosen.insert(index) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13))
                    .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 12.5))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.owner != nil || item.due != nil {
                        HStack(spacing: 5) {
                            if let owner = item.owner {
                                Chip(text: owner, tint: item.isMine ? .accentColor : .secondary)
                            }
                            if let due = item.due { Chip(text: "due \(MeetingDueDate.display(due))") }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// One action item of the summary, as information and not as a control: who, what, by when, and
/// where in the meeting it was said, which a click takes the person to.
private struct ActionItemLine: View {
    let item: MeetingActionItem

    @Environment(\.jumpToTranscript) private var jump

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•").font(.system(size: 13)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let owner = item.owner { Chip(text: owner, tint: item.isMine ? .accentColor : .secondary) }
                    Text(item.title)
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if item.due != nil || item.time != nil {
                    HStack(spacing: 8) {
                        if let due = item.due {
                            Label("Due \(MeetingDueDate.display(due))", systemImage: "calendar")
                                .labelStyle(CompactLabelStyle())
                        }
                        if let time = item.time, let seconds = MeetingTimecode.seconds(from: time) {
                            Button {
                                jump?(seconds)
                            } label: {
                                Label(time, systemImage: "text.bubble").labelStyle(CompactLabelStyle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                            .help("Show what was said at \(time)")
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
