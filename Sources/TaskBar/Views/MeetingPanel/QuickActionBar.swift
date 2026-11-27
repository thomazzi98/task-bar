import SwiftUI
import TaskBarCore

/// The four things worth one key during a call. The key cap shows the letter; the tooltip has the
/// whole combination, since every meeting key shares its modifiers.
struct QuickActionBar: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        HStack(spacing: 6) {
            button(.answer, label: "Answer", help: "Answer the last question", action: .answerLastQuestion, showsCue: meetings.questionIsWaiting)
            button(.say, label: "Say next", help: "Suggest what to say next", action: .whatToSayNow)
            button(.screen, label: "Screen", help: "Send a screenshot and answer", action: .screenshot(question: nil))
            button(.recap, label: "Catch up", help: "Catch me up on what was said", action: .recap(minutes: nil))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .disabled(meetings.assistantUnavailableReason != nil)
    }

    private func button(
        _ shortcut: MeetingShortcut,
        label: String,
        help: String,
        action: MeetingAction,
        showsCue: Bool = false
    ) -> some View {
        let combo = settings.shortcut(for: shortcut)
        let tooltip = meetings.assistantUnavailableReason ?? (combo.map { "\(help) (\($0.display))" } ?? help)
        return Button {
            meetings.run(action)
        } label: {
            HStack(spacing: 5) {
                KeyCap(label: combo?.keyLabel ?? shortcut.defaultCombo?.keyLabel ?? "")
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if showsCue {
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .accessibilityLabel(label)
        .accessibilityHint(showsCue ? "A question is waiting for an answer" : "")
    }
}
