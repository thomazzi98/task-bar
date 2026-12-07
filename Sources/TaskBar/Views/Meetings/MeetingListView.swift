import SwiftUI
import TaskBarCore

/// The past meetings, grouped by the day they started, narrowed by the tab's search field.
struct MeetingListView: View {
    let entries: [MeetingEntry]
    /// Meetings the last run left half way and that are not summarised yet: shown first, with their
    /// `Summarize now`, while nobody is searching.
    var pinned: [MeetingEntry] = []
    let query: String
    /// How many times Return was pressed in the search field. Each opens the first result.
    var submissions = 0

    @Environment(MeetingsViewModel.self) private var meetings
    /// Where the query is found in the text of each meeting, read after the person stops typing.
    @State private var contentMatches: [String: MeetingContentMatch] = [:]

    var body: some View {
        content
            .task(id: query) {
                guard !Search.terms(in: query).isEmpty else {
                    contentMatches = [:]
                    return
                }
                // Debounced: a file is read for each meeting, and typing changes the query often.
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                let found = await meetings.contentMatches(for: query, in: entries)
                if !Task.isCancelled { contentMatches = found }
            }
            .onChange(of: submissions) { openFirstResult() }
    }

    /// The meetings the query leaves, in the order they are listed.
    private var shown: [MeetingEntry] {
        entries.filter { MeetingSearchDocument(entry: $0).matches(query) || contentMatches[$0.id] != nil }
    }

    /// Return in the search field: the first meeting listed, opened where the query was found.
    private func openFirstResult() {
        guard !Search.terms(in: query).isEmpty,
              let first = MeetingHistory.groups(shown, startedAt: { $0.meeting.startedAt }).first?.items.first
        else { return }
        meetings.openMeeting(first.id, matching: contentMatches[first.id])
    }

    @ViewBuilder
    private var content: some View {
        let shown = self.shown
        if entries.isEmpty {
            if meetings.phase.canStart {
                Text("Record any call. TaskBar transcribes your microphone and this Mac's audio on this Mac, and Claude helps while you talk.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        } else if shown.isEmpty {
            Text("Nothing matches “\(query.trimmingCharacters(in: .whitespaces))”.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        } else {
            // Lazy: laying out every row of a long history at once is what made the tab slow to open.
            LazyVStack(alignment: .leading, spacing: 10) {
                if query.isEmpty, !pinned.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        Text("INTERRUPTED LAST TIME")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Design.amberText)
                            .kerning(0.4)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 2)
                        ForEach(pinned) { entry in
                            MeetingRow(entry: entry, match: nil)
                        }
                    }
                }
                ForEach(
                    MeetingHistory.groups(shown.filter { entry in query.isEmpty ? !pinned.contains { $0.id == entry.id } : true }, startedAt: { $0.meeting.startedAt }),
                    id: \.day
                ) { group in
                    LazyVStack(alignment: .leading, spacing: 2) {
                        Text(group.title.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .kerning(0.4)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 2)
                        ForEach(group.items) { entry in
                            MeetingRow(entry: entry, match: query.isEmpty ? nil : contentMatches[entry.id])
                        }
                    }
                }
            }
        }
    }
}

/// One past meeting: its title and when it ran, the start of its summary, and what is waiting to be
/// done with it (a summary to write, or action items).
private struct MeetingRow: View {
    let entry: MeetingEntry
    /// Where the search was found in the meeting's own text, shown under the row.
    var match: MeetingContentMatch?
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        let meeting = entry.meeting
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(meeting.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Chip(text: meeting.spokenLanguage.shortLabel)
            }
            Text(MeetingHistory.rowDetail(for: meeting))
                .font(.system(size: 11))
                .foregroundStyle(meeting.state == .interrupted ? AnyShapeStyle(Design.amberText) : AnyShapeStyle(.secondary))
                .monospacedDigit()
                .lineLimit(1)
            if let match {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: match.source == .transcript ? "text.bubble" : "doc.text")
                        .font(.system(size: 9.5))
                    Text(match.line).lineLimit(2)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel("Found in the \(match.source.rawValue): \(match.line)")
            }
            summaryLine
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        // A match in the transcript opens it at that line; anything else opens the summary.
        .onTapGesture { meetings.openMeeting(entry.id, matching: match) }
        .hoverHighlight()
        .contextMenu {
            Button("Open in Claude Code") { meetings.openInClaudeCode(entry) }
            Button("Continue in a new meeting") { meetings.continueMeeting(entry) }
                .disabled(!meetings.canContinue(entry))
            Button("Show in Finder") { meetings.revealInFinder(entry) }
        }
        // A row with its own button keeps it as a separate element for VoiceOver.
        .accessibilityElement(children: offersSummary ? .contain : .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the meeting")
    }

    /// The meeting has a transcript and no summary, and the row says so with a button.
    private var offersSummary: Bool {
        let meeting = entry.meeting
        return meeting.summary?.preview.isEmpty != false
            && (meeting.state == .interrupted || meeting.state == .ended)
            && (meeting.transcript.durationSeconds > 0 || meeting.transcript.words > 0)
    }

    @ViewBuilder
    private var summaryLine: some View {
        let meeting = entry.meeting
        if meetings.isSummarizing(entry) {
            SummaryProgressLine(entry: entry)
        } else if let summary = meeting.summary, !summary.preview.isEmpty {
            Text(summary.preview)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if summary.actionItemCount > 0 {
                Text(summary.actionItemCount == 1 ? "1 action item" : "\(summary.actionItemCount) action items")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        } else if meeting.state == .interrupted || meeting.state == .ended {
            HStack(spacing: 8) {
                Text(meetings.summaryFailures[entry.id].map { "Summary failed: \($0)" }
                    ?? (meeting.transcript.words > 0 || meeting.transcript.durationSeconds > 0 ? "No summary yet" : "Nothing was transcribed"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if meeting.transcript.durationSeconds > 0 || meeting.transcript.words > 0 {
                    PillButton(title: "Summarize now", symbol: "sparkles", tint: .accentColor) {
                        meetings.summarizeNow(entry)
                    }
                }
            }
        }
    }
}
