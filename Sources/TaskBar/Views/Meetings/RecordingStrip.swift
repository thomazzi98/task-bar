import SwiftUI
import TaskBarCore

/// Replaces the next-event strip on every tab while a meeting records, so the recording is never
/// out of sight: `● Recording · Design review · 12:47   [Panel] [Stop]`.
struct RecordingStrip: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(ScreenRecordingViewModel.self) private var screenRecording
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        let isPaused = meetings.phase == .paused
        HStack(spacing: 7) {
            Circle()
                .fill(isPaused ? Color.orange : Color.red)
                .frame(width: 8, height: 8)
            Text(isPaused ? "Paused" : "Recording")
                .font(.system(size: 12, weight: .semibold))
            Text("·").foregroundStyle(.tertiary)
            Text(meetings.liveTitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(meetings.timerText(at: context.date))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            .fixedSize()
            // The screen is being recorded too: a quiet mark, in the strip's own grey, never red.
            if screenRecording.phase.showsStopControl {
                let screenIsPaused = screenRecording.isPaused
                let markHelp = screenIsPaused
                    ? ScreenRecordingLabels.meetingStripPausedMarkHelp
                    : ScreenRecordingLabels.stripMarkHelp(meetingIsPaused: isPaused)
                Image(systemName: screenIsPaused ? "pause.circle" : "record.circle")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help(markHelp)
                    .accessibilityLabel(markHelp)
            }
            Spacer(minLength: 6)
            PillButton(title: "Panel", symbol: "rectangle.on.rectangle", tint: .secondary) {
                meetings.openPanel()
            }
            .help("Show the meeting panel")
            ConfirmButton(
                symbol: "stop.fill",
                confirmTitle: MeetingLabels.stop(summarizes: settings.summarizesOnStop),
                help: "Stop recording",
                look: .pill(title: "Stop")
            ) {
                meetings.stopRecording()
            }
            .disabled(meetings.isStopping)
        }
        .padding(.horizontal, Design.gutter)
        .frame(height: 34)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isPaused ? "A meeting is paused" : "A meeting is recording")
    }
}
