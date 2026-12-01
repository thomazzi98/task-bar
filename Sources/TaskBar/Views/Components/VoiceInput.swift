import AppKit
import SwiftUI
import TaskBarCore

// Dictation and "Tidy up" for the app's single-line and short text fields: `voiceInput` adds the
// buttons to a field, `VoiceInputStatus` shows what they are doing under it. Both go through the
// shared `TextAssistant`, so one dictation or rewrite runs at a time in the whole app.
//
// Not every field offers them, on purpose:
// - Search fields, addresses, folder names and the model's name: text the recogniser cannot spell,
//   or that is not prose.
// - The live meeting panel's question field. The microphone is in the call: what is dictated there
//   would be heard by the other side unless the call is muted, and the meeting's own recogniser
//   would write it into the transcript as something "Me" said.

extension View {
    /// Adds a microphone button at the trailing edge of a text field, and, with `tidyUp`, a button
    /// that rewrites what the field holds. Apply it to the `TextField` itself, before the box or
    /// background the field sits in, so the buttons are inside it.
    ///
    /// The buttons show while the field has the keyboard or the pointer, or is working, and keep their
    /// room otherwise: a list of fields is not a wall of icons, and a field never changes size or
    /// wraps differently as the pointer moves. Words are inserted at the caret, or appended when it
    /// is not known. `targetID` must be unique to the field and stable. `onSubmit` replaces the
    /// field's own `onSubmit`: Return stops a dictation, waits for its last words, and then does it.
    func voiceInput(
        targetID: String,
        text: Binding<String>,
        tidyUp: PolishStyle? = nil,
        isSingleLine: Bool = true,
        onSubmit: (() -> Void)? = nil
    ) -> some View {
        modifier(VoiceInputModifier(
            targetID: targetID, text: text, tidyUp: tidyUp, isSingleLine: isSingleLine, onSubmit: onSubmit
        ))
    }
}

extension View {
    /// For a field whose text is saved by `commit` on Return or when the person leaves it. The
    /// microphone button works without the keyboard, and then neither happens, so what was dictated
    /// would be shown and never saved. This saves it too: a change made while the field has no focus and
    /// nothing is being dictated into it (the last words of a dictation, a Whisper rewrite that arrives
    /// after it), the end of a dictation into a field without focus, and the field going away (Back,
    /// Escape) with whatever it holds. `commit` must do nothing when there is nothing new to save.
    func commitsDictation(targetID: String, text: String, isFocused: Bool, commit: @escaping () -> Void) -> some View {
        modifier(DictationCommitModifier(targetID: targetID, text: text, isFocused: isFocused, commit: commit))
    }
}

private struct DictationCommitModifier: ViewModifier {
    let targetID: String
    let text: String
    let isFocused: Bool
    let commit: () -> Void

    @Environment(TextAssistant.self) private var assistant

    func body(content: Content) -> some View {
        content
            .onChange(of: text) {
                if !isFocused, !assistant.isDictating(targetID) { commit() }
            }
            .onChange(of: assistant.isDictating(targetID)) { wasDictating, isDictating in
                if wasDictating, !isDictating, !isFocused { commit() }
            }
            .onDisappear(perform: commit)
    }
}

// MARK: - The field's buttons

private struct VoiceInputModifier: ViewModifier {
    let targetID: String
    @Binding var text: String
    let tidyUp: PolishStyle?
    let isSingleLine: Bool
    let onSubmit: (() -> Void)?

    @Environment(TextAssistant.self) private var assistant
    @State private var locator = FieldLocator()
    @State private var isFocused = false
    @State private var isHovered = false
    /// What the field held after the last words dictated into it. Any other text is the person typing.
    @State private var expectedText = ""

    func body(content: Content) -> some View {
        // The buttons lie over room kept at the end of the field, and are not a neighbour of it in a
        // stack: a text field of several lines is measured again for every width a stack asks about,
        // and measured so its height did not always come out the same.
        content
            .padding(.trailing, reservedWidth)
            .overlay(alignment: .topTrailing) { controls }
            .background(FieldProbe(locator: locator, onChange: focusMayHaveChanged))
        .onHover { isHovered = $0 }
        .onChange(of: text) { _, newText in
            // Typing takes over from the dictation: the words still coming must not overwrite it.
            if assistant.isDictating(targetID), newText != expectedText {
                assistant.detachDictation(from: targetID)
            }
        }
        .onSubmit(submit)
        .onDisappear { assistant.forget(targetID: targetID) }
    }

    // MARK: Buttons

    private var isDictating: Bool { assistant.isDictating(targetID) }
    private var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The room the buttons take at the end of the field: a slot for each, also when it is not shown.
    private var reservedWidth: CGFloat {
        let slots = 1 + (tidyUp == nil ? 0 : 1) + (assistant.canRevert(targetID, currentText: text) ? 1 : 0)
        return CGFloat(slots) * FieldButton.width + 2
    }

    private var showsControls: Bool {
        isFocused || isHovered || assistant.showsFieldControlsAlways
            || isDictating || assistant.isPolishing(targetID)
            || assistant.proposal(for: targetID) != nil || assistant.error(for: targetID) != nil
    }

    private var controls: some View {
        HStack(spacing: 0) {
            if assistant.canRevert(targetID, currentText: text) {
                FieldButton(symbol: "arrow.uturn.backward", help: "Restore the text from before the rewrite") {
                    assistant.revert(targetID: targetID, currentText: text) { text = $0 }
                }
            }
            if let style = tidyUp {
                let isPolishing = assistant.isPolishing(targetID)
                let wand = RewriteRules.wand(
                    style: style, isRewritingHere: isPolishing, isRewritingElsewhere: assistant.isTidyingUp, isDictatingHere: isDictating
                )
                FieldButton(symbol: "wand.and.stars", help: wand.help, isWorking: isPolishing) {
                    assistant.polish(targetID: targetID, text: text, style: style)
                }
                .disabled(!wand.isEnabled)
                // The slot stays, so the field does not change size when the first letter is typed.
                .opacity(isBlank && !isPolishing ? 0 : 1)
                .allowsHitTesting(!isBlank)
            }
            FieldButton(
                symbol: isDictating ? "mic.fill" : "mic",
                help: assistant.microphoneHelp(for: targetID),
                isActive: isDictating,
                tint: .red,
                isWorking: isDictating && assistant.dictationState != .listening,
                action: toggleDictation
            )
        }
        .opacity(showsControls ? 1 : 0)
        .allowsHitTesting(showsControls)
        .animation(.easeOut(duration: 0.12), value: showsControls)
    }

    // MARK: Actions

    private func toggleDictation() {
        expectedText = text
        assistant.toggleDictation(
            targetID: targetID,
            text: text,
            insertionOffset: locator.insertionOffset,
            singleLine: isSingleLine,
            placeCaret: { offset in locator.placeCaret(offset, whenFieldShows: { text }) },
            read: { text },
            write: { composed in
                expectedText = composed
                text = composed
            }
        )
    }

    private func submit() {
        guard let onSubmit else {
            // Return ends the dictation it is pressed in, not one in another field.
            if isDictating { assistant.stopDictation() }
            return
        }
        guard isDictating else { return onSubmit() }
        // What the field holds must include the last words, which the recogniser delivers as it stops.
        Task {
            await assistant.stopDictationAndWait()
            onSubmit()
        }
    }

    // MARK: Focus

    /// Called when the window's first responder or key window changed, or the field came into the
    /// window. It is looked at again a turn later: a field that loses the keyboard for an instant, as one
    /// does while Return is handled, does not blink its buttons, and no state is changed while a view
    /// is being put in a window.
    private func focusMayHaveChanged() {
        Task { @MainActor in
            await Task.yield()
            setFocused(locator.isEditing)
        }
    }

    private func setFocused(_ focused: Bool) {
        guard focused != isFocused else { return }
        isFocused = focused
        if focused {
            assistant.fieldGainedFocus(TextAssistant.FocusedField(targetID: targetID, toggleDictation: toggleDictation))
        } else {
            assistant.fieldLostFocus(targetID: targetID)
        }
    }
}

/// A button of a field's trailing edge: smaller than a toolbar's, so the field keeps its height.
private struct FieldButton: View {
    let symbol: String
    let help: String
    var isActive = false
    var tint: Color = .accentColor
    /// A spinner stands in for the symbol: the work has started and the button is not for clicking.
    var isWorking = false
    let action: () -> Void

    @State private var isHovered = false

    static let width: CGFloat = 22

    var body: some View {
        Button(action: action) {
            ZStack {
                if isWorking {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isActive ? AnyShapeStyle(tint) : AnyShapeStyle(.secondary))
                }
            }
            .frame(width: Self.width, height: 15)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(isActive ? 0.10 : isHovered ? 0.07 : 0))
            )
            // A larger target than the picture: the field is not made taller for it.
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - What the buttons are doing

/// What dictation and "Tidy up" are doing for a field, shown under it: a message, a rewrite waiting to
/// be accepted, a rewrite that can still be undone. Nothing, and no room, when there is nothing to say.
struct VoiceInputStatus: View {
    let targetID: String
    @Binding var text: String
    /// Room beside and under what it shows, for a field laid out with its own margins. None is added
    /// when there is nothing to show.
    var horizontalPadding: CGFloat = 0
    var bottomPadding: CGFloat = 0

    @Environment(TextAssistant.self) private var assistant
    @Environment(AppState.self) private var appState
    private enum Row {
        case message(String)
        case polishing
        case proposal(TextAssistant.Proposal)
        /// What the field is waiting for when that takes a while, such as a speech model being downloaded.
        case waiting(String)
        /// A meeting is recording and hears what is dictated, which also goes into its transcript.
        case meetingHearsIt(String)
        /// Whisper is rewriting what was just dictated.
        case improving
        case rewritten
    }

    private var row: Row? {
        if let message = assistant.error(for: targetID) { return .message(message) }
        if assistant.isPolishing(targetID) { return .polishing }
        if let proposal = assistant.proposal(for: targetID) { return .proposal(proposal) }
        if assistant.isDictating(targetID), case .preparing(let status) = assistant.dictationState,
           status != TextAssistant.defaultPreparingStatus, status != TextAssistant.finishingStatus {
            return .waiting(status)
        }
        // Said under the field itself, since the shortcut that starts a dictation has no tooltip.
        if assistant.isDictating(targetID), let notice = assistant.meetingNotice() { return .meetingHearsIt(notice) }
        if assistant.isImproving(targetID) { return .improving }
        if assistant.canRevert(targetID, currentText: text) { return .rewritten }
        return nil
    }

    var body: some View {
        if let row {
            content(of: row)
                .padding(.top, 4)
                .padding(.bottom, bottomPadding)
                .padding(.horizontal, horizontalPadding)
        }
    }

    @ViewBuilder
    private func content(of row: Row) -> some View {
        switch row {
        case .message(let message):
            NoticeBanner(text: message) { assistant.clearError() }
        case .polishing:
            line {
                ProgressView().controlSize(.small).scaleEffect(0.8)
                Text("Tidying up…")
                Button("Cancel") { assistant.cancelPolish() }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
            }
        case .proposal(let proposal):
            RewriteProposalCard(proposal: proposal) {
                assistant.discardProposal()
            } onApply: {
                if assistant.applyProposal(currentText: text, write: { text = $0 }) {
                    appState.showToast("Rewrite applied")
                }
            }
        case .waiting(let status):
            line {
                ProgressView().controlSize(.small).scaleEffect(0.8)
                Text(status)
            }
        case .meetingHearsIt(let notice):
            line {
                Image(systemName: "info.circle")
                Text(notice).fixedSize(horizontal: false, vertical: true)
            }
        case .improving:
            line {
                ProgressView().controlSize(.small).scaleEffect(0.8)
                Text("Improving…")
            }
        case .rewritten:
            line {
                Image(systemName: "sparkles").foregroundStyle(Color.accentColor)
                Text("Rewritten.")
                Spacer(minLength: 4)
                PillButton(title: "Restore", symbol: "arrow.uturn.backward", tint: .secondary) {
                    assistant.revert(targetID: targetID, currentText: text) { text = $0 }
                }
                .help("Restore the text from before the rewrite")
            }
        }
    }

    private func line(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 7, content: content)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
    }
}

/// The header of a rewrite waiting for an answer: what it is, which model wrote it, Discard and Apply.
/// The notes editor shows it over the rewritten note, a text field over the rewritten text.
struct RewriteProposalHeader: View {
    let engineName: String
    let onDiscard: () -> Void
    let onApply: () -> Void

    var body: some View {
        // The model's name goes first when the width is short: the title and the two buttons stay.
        ViewThatFits(in: .horizontal) {
            header(showsEngine: true)
            header(showsEngine: false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.08))
    }

    private func header(showsEngine: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(Color.accentColor)
            Text("Suggested rewrite")
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
            if showsEngine {
                Text("· \(engineName)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 4)
            PillButton(title: "Discard", tint: .secondary, action: onDiscard)
            PillButton(title: "Apply", symbol: "checkmark", isProminent: true, action: onApply)
        }
    }
}

/// A rewrite of a field's text, as plain text under the header that accepts or discards it.
private struct RewriteProposalCard: View {
    let proposal: TextAssistant.Proposal
    let onDiscard: () -> Void
    let onApply: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            RewriteProposalHeader(engineName: proposal.engineName, onDiscard: onDiscard, onApply: onApply)
            Text(proposal.rewritten)
                .font(.system(size: 12.5))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - Finding the field in the window

/// Finds the text field a `FieldProbe` sits behind, among what the window is editing.
///
/// A focused `TextField` is edited by the window's field editor, an `NSTextView` that lives inside
/// the field and whose selection is the caret. SwiftUI does not say which field that is, but the
/// editor is inside the field's frame, so the probe's own frame, which is the field's and its
/// buttons', tells.
@MainActor
final class FieldLocator {
    fileprivate weak var anchor: NSView?

    /// The window's text editor, when it is editing the field this locator sits behind.
    var editor: NSTextView? {
        guard let anchor, let window = anchor.window, let textView = window.firstResponder as? NSTextView else {
            return nil
        }
        let field = anchor.convert(anchor.bounds, to: nil)
        let editing = textView.convert(textView.bounds, to: nil)
        return field.contains(CGPoint(x: editing.midX, y: editing.midY)) ? textView : nil
    }

    /// Whether the field has the keyboard.
    var isEditing: Bool {
        editor != nil && anchor?.window?.isKeyWindow == true
    }

    /// Where words are inserted: the end of the selection, so a selected text is added to and never
    /// replaced. `nil` when the field is not being edited, which appends.
    var insertionOffset: Int? {
        editor.map { NSMaxRange($0.selectedRange()) }
    }

    /// The newest request to place the caret. A request that is still waiting for the field when the
    /// next words arrive is dropped: its offset belongs to a text that is no longer the field's.
    private var caretTask: Task<Void, Never>?
    /// How often, and how far apart, the field is looked at: about a fifth of a second in all, and only
    /// while words are being written into it.
    private static let caretAttempts = 12
    private static let caretRetry = Duration.milliseconds(16)

    /// Puts the caret at `offset` once the field shows `current`. A new text moves the caret to
    /// its end, and the field takes the text a moment after it was set: how long, depends on what else
    /// the window is drawing, so the field is looked at again at intervals and not in a quick run of
    /// turns that can all come before it has taken anything. One that never shows `current` (the person
    /// typed) leaves the caret where the person put it.
    func placeCaret(_ offset: Int, whenFieldShows current: @escaping () -> String) {
        caretTask?.cancel()
        caretTask = Task { @MainActor [weak self] in
            for attempt in 0..<Self.caretAttempts {
                if attempt > 0 { try? await Task.sleep(for: Self.caretRetry) }
                guard !Task.isCancelled, let editor = self?.editor else { return }
                if editor.string == current() {
                    editor.setSelectedRange(NSRange(location: min(offset, editor.string.utf16.count), length: 0))
                    return
                }
            }
        }
    }
}

/// An invisible view behind a field (or the notes editor) that says when the window's focus changes,
/// so the field can show its buttons, and ⌘D can find it, while it has the keyboard. The window's
/// first responder is observed, not polled.
struct FieldProbe: NSViewRepresentable {
    let locator: FieldLocator
    let onChange: () -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = onChange
        locator.anchor = view
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.onChange = onChange
        locator.anchor = view
    }
}

final class ProbeView: NSView {
    var onChange: (() -> Void)?
    private var observation: NSKeyValueObservation?
    private var tokens: [any NSObjectProtocol] = []

    /// Never takes a click: it is only behind the field.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        stopObserving()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        observation = window.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.onChange?() }
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange?() }
            })
        }
        onChange?()
    }

    private func stopObserving() {
        observation = nil
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens = []
    }
}
