import SwiftUI
import TaskBarCore

/// The question box at the foot of the panel, or inside the compact strip. It is the panel's own
/// field and not the popover's `QuickAddField`: it must send to the meeting's assistant, and hand
/// focus back when it is done.
///
/// Return sends the text and gives focus back to the app the user was in; Option-Return sends it
/// with a screenshot of the screen, which the camera button also does. Escape gives focus back
/// without sending (the panel's key routing handles that). What is typed lives in the panel's
/// model, so the same text is read whichever field is on screen.
struct AskField: View {
    var isCompact = false

    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(SettingsStore.self) private var settings

    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var panel = panel
        let combo = settings.askShortcut
        HStack(spacing: 8) {
            Image(systemName: "text.bubble")
                .font(.system(size: 11.5))
                .foregroundStyle(isFocused ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
            TextField("Ask about this meeting…", text: $panel.askText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isFocused)
                .onSubmit { panel.submitAsk(withScreenshot: panel.includesScreenshot) }
                .accessibilityLabel("Ask about this meeting")
            Button {
                panel.includesScreenshot.toggle()
            } label: {
                Image(systemName: panel.includesScreenshot ? "camera.fill" : "camera")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(panel.includesScreenshot ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Include a screenshot of my screen (⌥Return)")
            .accessibilityLabel("Include a screenshot of my screen")
            .accessibilityAddTraits(panel.includesScreenshot ? .isSelected : [])
            if !isCompact {
                KeyCap(label: combo?.keyLabel ?? MeetingShortcut.ask.defaultCombo?.keyLabel ?? "Q")
                    .help(combo.map { "Focus this field (\($0.display))" } ?? "Focus this field")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isCompact ? 6 : 9)
        .background(Color.primary.opacity(isFocused ? 0.06 : 0.03), in: RoundedRectangle(cornerRadius: isCompact ? 8 : 0, style: .continuous))
        .overlay(alignment: .top) {
            if !isCompact { Rectangle().fill(Color.accentColor.opacity(isFocused ? 0.5 : 0)).frame(height: 1) }
        }
        .disabled(meetings.assistantUnavailableReason != nil)
        // While the field has focus the assistant leaves the other side's questions to the person.
        .onChange(of: isFocused) { panel.onAskFocusChange() }
        .onDisappear { panel.onAskFocusChange() }
        // The flag is read when the field appears too, because the compact strip's field only
        // exists once the Ask key has opened it.
        .onChange(of: panel.wantsAskFocus, initial: true) {
            guard panel.wantsAskFocus else { return }
            panel.wantsAskFocus = false
            isFocused = true
        }
    }
}
