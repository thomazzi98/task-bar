import SwiftUI
import TaskBarCore

/// "Writing the summary… 12 s" with the way out: the line shown wherever a summary is being written
/// for a meeting, which is a job on the saved meeting and goes on whatever else is recording.
struct SummaryProgressLine: View {
    let entry: MeetingEntry
    var showsSkip = true

    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = meetings.summaryStartedAt[entry.id].map { max(Int(context.date.timeIntervalSince($0)), 0) } ?? 0
            HStack(spacing: 7) {
                ProgressView().controlSize(.small).scaleEffect(0.8)
                Text("Writing the summary…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("\(seconds) s")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if showsSkip {
                    PillButton(title: "Skip summary", symbol: "forward.end", tint: .secondary) { meetings.skipSummary(entry) }
                        .help("Stop writing the summary and keep the meeting as it is")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Writing the summary, \(seconds) seconds")
        }
    }
}
