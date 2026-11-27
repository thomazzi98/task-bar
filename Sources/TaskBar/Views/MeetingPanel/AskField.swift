import SwiftUI
import TaskBarCore

/// The question box at the foot of the panel. It is the panel's own field and not the popover's
/// `QuickAddField`: it must send to the meeting's assistant, and hand focus back when it is done.
///
/// Return sends and gives focus back to the app the user was in; Escape gives focus back without
/// sending (the panel's key routing handles that).
struct AskField: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(SettingsStore.self) private var settings

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let combo = settings.askShortcut
        HStack(spacing: 8) {
            Image(systemName: "text.bubble")
                .font(.system(size: 11.5))
                .foregroundStyle(isFocused ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
            TextField("Ask about this meeting…", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isFocused)
                .onSubmit(send)
                .accessibilityLabel("Ask about this meeting")
            KeyCap(label: combo?.keyLabel ?? MeetingShortcut.ask.defaultCombo?.keyLabel ?? "Q")
                .help(combo.map { "Focus this field (\($0.display))" } ?? "Focus this field")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(isFocused ? 0.06 : 0.03))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.accentColor.opacity(isFocused ? 0.5 : 0)).frame(height: 1)
        }
        .disabled(meetings.assistantUnavailableReason != nil)
        // The flag is read when the field appears too, because asking from the compact strip first
        // expands the panel and only then has a field to focus.
        .onChange(of: panel.wantsAskFocus, initial: true) {
            guard panel.wantsAskFocus else { return }
            panel.wantsAskFocus = false
            isFocused = true
        }
    }

    private func send() {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        meetings.run(.question(question))
        text = ""
        isFocused = false
        panel.giveFocusBack()
    }
}
