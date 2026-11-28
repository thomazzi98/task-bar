import SwiftUI
import TaskBarCore

/// The past meetings, grouped by the day they started, narrowed by the tab's search field.
struct MeetingListView: View {
    let entries: [MeetingEntry]
    let query: String

    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        let shown = entries.filter { MeetingSearchDocument(entry: $0).matches(query) }
        if entries.isEmpty {
            if meetings.phase.canStart {
                Text("Record any call. TaskBar transcribes your microphone and this Mac's audio on this Mac, and Claude helps while you talk.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        } else if shown.isEmpty {
            Text("Nothing matches “\(query.trimmingCharacters(in: .whitespaces))”.")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 4)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(MeetingHistory.groups(shown, startedAt: { $0.meeting.startedAt }), id: \.day) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .kerning(0.4)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 2)
                        ForEach(group.items) { entry in
                            MeetingRow(entry: entry)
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
                .foregroundStyle(meeting.state == .interrupted ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.tertiary))
                .monospacedDigit()
                .lineLimit(1)
            summaryLine
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { meetings.selectMeeting(entry.id) }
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
        let isWorking = meetings.busyEntries.contains(entry.id) || meeting.state == .summarizing
        if isWorking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).scaleEffect(0.7)
                Text("Summarizing…").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        } else if let summary = meeting.summary, !summary.preview.isEmpty {
            Text(summary.preview)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if summary.actionItemCount > 0 {
                Text(summary.actionItemCount == 1 ? "1 action item" : "\(summary.actionItemCount) action items")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        } else if meeting.state == .interrupted || meeting.state == .ended {
            HStack(spacing: 8) {
                Text(meeting.transcript.words > 0 || meeting.transcript.durationSeconds > 0 ? "No summary yet" : "Nothing was transcribed")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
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
