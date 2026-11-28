import SwiftUI
import TaskBarCore

/// One saved meeting: its summary, its transcript and the questions asked, with everything that can
/// be done with them. The screen reads the meeting's folder (`MeetingDetail`); nothing here needs a
/// running session until a question is asked.
struct MeetingDetailView: View {
    let entry: MeetingEntry

    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(TasksViewModel.self) private var tasks
    @Environment(NotesViewModel.self) private var notes
    @State private var title: String
    @State private var segment = MeetingDetailSegment.summary
    @State private var isChoosingItems = false
    @State private var chosenItems: Set<Int> = []
    @State private var question = ""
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
                        help: "Move this meeting's folder to the Trash and delete its Claude session"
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
        .task(id: entry.meeting) { await meetings.loadDetail(for: entry) }
        .onAppear {
            if let opening = meetings.library.openingSegment { segment = opening }
            if meetings.library.opensItemChooser { beginChoosingItems() }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Untitled meeting", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .semibold))
                .focused($titleIsFocused)
                .onSubmit(commitTitle)
                .onChange(of: titleIsFocused) { _, isFocused in
                    if !isFocused { commitTitle() }
                }
            Text(MeetingHistory.headerLine(for: entry.meeting))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .help(usageHelp)
            continuationLinks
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
            Button("Copy summary") { meetings.copySummary(entry) }.disabled(!hasSummary)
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
            Button("Continue in a new meeting") { meetings.continueMeeting(entry) }
                .disabled(!canContinue)
            Button("Rename") { titleIsFocused = true }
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
                MeetingTranscriptList(turns: detail.turns, names: detail.names)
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
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                    Text("Writing the summary…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if !streaming.isEmpty {
                    MarkdownPreview(text: streaming, scrolls: false, insets: EdgeInsets())
                        .opensOnlyWebLinks()
                }
            }
        } else if let summary = detail?.summary {
            VStack(alignment: .leading, spacing: 12) {
                MarkdownPreview(text: summary, scrolls: false, insets: EdgeInsets())
                    .opensOnlyWebLinks()
                exports
            }
        } else if detail == nil {
            loading
        } else {
            noSummary
        }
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
                .foregroundStyle(.tertiary)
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
                    if meetings.exportedTask(for: entry, in: tasks) != nil {
                        PillButton(title: "Show in Tasks", symbol: "checklist", tint: .secondary) {
                            meetings.showInTasks(entry, tasks: tasks)
                        }
                    } else if !items.isEmpty {
                        PillButton(title: "Add \(items.count == 1 ? "action item" : "action items") to Tasks", symbol: "checklist") {
                            beginChoosingItems()
                        }
                    }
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

    private var askBar: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.6)
            HStack(spacing: 7) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 11.5))
                    .foregroundStyle(questionIsFocused ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                TextField("Ask about this meeting…", text: $question)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($questionIsFocused)
                    .onSubmit(ask)
                if meetings.busyEntries.contains(entry.id) {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                } else {
                    Button(action: ask) {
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
                            if let due = item.due { Chip(text: "due \(due)") }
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
