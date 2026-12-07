import SwiftUI
import TaskBarCore

/// The items of every model menu, so the pickers and the panel's `…` menu list the same choices:
/// the three "latest" aliases, a submenu for each model family, Claude Code's own default and
/// "Other…" for a name typed by hand.
struct MeetingModelMenuItems: View {
    let selection: MeetingModelChoice?
    let onSelect: (MeetingModelChoice) -> Void
    let onOther: () -> Void

    var body: some View {
        ForEach(MeetingModelCatalogue.latest.options) { entry(MeetingModelChoice($0)) }
        Divider()
        ForEach(MeetingModelCatalogue.families) { family in
            Menu(family.title) {
                ForEach(family.options) { entry(MeetingModelChoice($0)) }
            }
        }
        Divider()
        entry(.claudeCodeDefault)
        // A name that was typed is in no submenu, so it is listed (and checked) here.
        if let selection, selection.isCustom { entry(selection) }
        Button("Other…", action: onOther)
    }

    private func entry(_ choice: MeetingModelChoice) -> some View {
        // A toggle is how a menu item gets its check mark.
        Toggle(choice.title, isOn: Binding(get: { choice == selection }, set: { _ in onSelect(choice) }))
    }
}

/// A model menu, and after "Other…" a field to type a model name in.
///
/// The name is only taken once it is valid (`MeetingModelChoice.parse`): Return or leaving the
/// field applies it, Escape drops it, and while the text is not a usable name the field says so and
/// the selection stays as it was.
struct MeetingModelPicker: View {
    enum Style {
        /// The small rounded label of the meeting setup rows; the field opens beside it.
        case chip
        /// The larger label of the Settings rows, drawn like their pop-up buttons; the field opens below it.
        case native
    }

    @Binding var selection: MeetingModelChoice?
    /// What "no model" is called when the choice is optional: the preset editor's "use the default".
    var unsetTitle: String?
    var style: Style = .chip
    /// What a screen reader calls the menu: the row it stands in.
    var accessibilityTitle = "Live model"

    @State private var isTyping = false
    @State private var typed = ""
    @FocusState private var fieldHasFocus: Bool

    init(selection: Binding<MeetingModelChoice?>, unsetTitle: String? = nil, style: Style = .chip) {
        _selection = selection
        self.unsetTitle = unsetTitle
        self.style = style
    }

    init(selection: Binding<MeetingModelChoice>, style: Style = .chip) {
        self.init(
            selection: Binding<MeetingModelChoice?>(
                get: { selection.wrappedValue },
                set: { if let value = $0 { selection.wrappedValue = value } }
            ),
            style: style
        )
    }

    var body: some View {
        switch style {
        case .chip:
            HStack(spacing: 6) {
                menu
                if isTyping { field }
            }
        case .native:
            VStack(alignment: .trailing, spacing: 5) {
                menu
                if isTyping { field }
            }
        }
    }

    /// The same picker, named for the row it stands in.
    func titled(_ title: String) -> Self {
        var copy = self
        copy.accessibilityTitle = title
        return copy
    }

    // MARK: Menu

    private var menu: some View {
        Menu {
            if let unsetTitle {
                Toggle(unsetTitle, isOn: Binding(get: { selection == nil }, set: { _ in selection = nil }))
                Divider()
            }
            MeetingModelMenuItems(selection: selection, onSelect: { selection = $0; isTyping = false }, onOther: beginTyping)
        } label: {
            label
        }
        .plainMenu()
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(selection?.title ?? unsetTitle ?? "")
    }

    @ViewBuilder
    private var label: some View {
        let title = selection?.shortLabel ?? unsetTitle ?? "Default"
        switch style {
        case .chip:
            HStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
        case .native:
            // Drawn to match the pop-up buttons of the Settings rows around it. A typed name can
            // be long, so the label is cut; the menu lists it whole.
            let full = selection?.title ?? unsetTitle ?? "Default"
            HStack(spacing: 8) {
                Text(full.count > 36 ? String(full.prefix(35)) + "…" : full)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
        }
    }

    // MARK: Typing a name

    private var field: some View {
        let isInvalid = !typed.trimmingCharacters(in: .whitespaces).isEmpty
            && MeetingModelChoice.parse(typed) == nil
        return TextField("claude-opus-5-5", text: $typed)
            .textFieldStyle(.plain)
            .font(.system(size: 11.5, design: .monospaced))
            .focused($fieldHasFocus)
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .frame(width: 150)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isInvalid ? Color.orange : Color.accentColor.opacity(0.5), lineWidth: 1)
            )
            .onAppear { fieldHasFocus = true }
            .onSubmit(applyTypedName)
            .onExitCommand { isTyping = false }
            .onChange(of: fieldHasFocus) { _, hasFocus in
                // Clicking away keeps a usable name and drops one that is not. An empty field is left
                // open: the menu closing as "Other…" is chosen briefly takes the focus with it.
                if !hasFocus, !typed.isEmpty { applyTypedName() }
            }
            .help(isInvalid
                ? "A model name has letters, digits and . - _ : [ ] / @ only."
                : "A model name or alias, passed to Claude Code as it is. Return to use it.")
            .accessibilityLabel("Model name")
    }

    private func beginTyping() {
        typed = selection?.isCustom == true ? selection?.storedValue ?? "" : ""
        isTyping = true
    }

    private func applyTypedName() {
        guard isTyping else { return }
        if let choice = MeetingModelChoice.parse(typed) { selection = choice }
        isTyping = false
    }
}

/// The card behind "Other…" in the panel's model menu, for naming a model during a meeting. A menu
/// cannot hold a text field, so this opens over the panel the way the share check does.
struct ModelNameCard: View {
    let onUse: (MeetingModelChoice) -> Void
    let onClose: () -> Void

    @State private var typed = ""
    @FocusState private var hasFocus: Bool

    var body: some View {
        let choice = MeetingModelChoice.parse(typed)
        let isInvalid = !typed.trimmingCharacters(in: .whitespaces).isEmpty && choice == nil
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("Another model")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 4)
                PanelIconButton(symbol: "xmark", help: "Close", action: onClose)
            }

            TextField("claude-opus-5-5", text: $typed)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, design: .monospaced))
                .focused($hasFocus)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isInvalid ? Color.orange : Color.clear, lineWidth: 1)
                )
                .onSubmit { use(choice) }
                .onExitCommand(perform: onClose)
                .accessibilityLabel("Model name")

            Text(isInvalid
                ? "A model name has letters, digits and . - _ : [ ] / @ only."
                : "A model name or alias, passed to Claude Code as it is. If it does not exist, the answer says so.")
                .font(.system(size: 11.5))
                .foregroundStyle(isInvalid ? Design.amberText : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                PillButton(title: "Cancel", tint: .secondary, action: onClose)
                PillButton(title: "Use this model", isProminent: true) { use(choice) }
                    .disabled(choice == nil)
                    .opacity(choice == nil ? 0.5 : 1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Opaque, like the share check's card: it sits over the answer.
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Choose a model")
        .onAppear { hasFocus = true }
    }

    private func use(_ choice: MeetingModelChoice?) {
        guard let choice else { return }
        onUse(choice)
        onClose()
    }
}
