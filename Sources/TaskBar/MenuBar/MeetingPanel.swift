import AppKit
import Observation
import TaskBarCore

/// The floating window the user watches during a call: a second non-activating panel, resizable
/// and draggable by its header, that never takes keyboard focus unless asked to.
final class MeetingPanel: KeyRoutingPanel {
    /// Called for every mouse press inside the panel, before it is handled.
    var onMouseDown: (() -> Void)?
    /// Called for Option-Return while a text field has focus. Return `true` when it was handled.
    var onOptionReturn: (() -> Bool)?

    init(contentSize: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView, .resizable]
        )
        // A click on a text field makes it key; a click on a button does not.
        becomesKeyOnlyIfNeeded = true
        // The header is the drag region (see `PanelDragRegion`); dragging from the answer would
        // fight with selecting its text.
        isMovable = true
        isMovableByWindowBackground = false
        minSize = PanelPlacement.minimumSize
        maxSize = PanelPlacement.maximumSize
        title = "Meeting panel"
        // Legacy screen capturers honour this. It is not a promise: the interface never claims
        // the panel is hidden from a screen share, and says plainly when it would be visible.
        sharingType = .none
    }

    /// Buttons act on the first click, without first making the panel key.
    override var acceptsFirstMouse: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            onMouseDown?()
        }
        // Option-Return sends the question with a screenshot. The text field would otherwise take
        // it for a line break, so it is routed here before the field sees it.
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .keyDown, event.keyCode == 36 || event.keyCode == 76, flags == .option,
           (firstResponder as? NSTextView)?.isFieldEditor == true, onOptionReturn?() == true {
            return
        }
        super.sendEvent(event)
    }
}

/// What the panel's views share with the window that holds them: the mode, what the header says
/// about screen sharing, and how to reach the controller. Kept apart from `MeetingsViewModel`,
/// which knows nothing about windows.
@MainActor
@Observable
final class MeetingPanelModel {
    /// The panel is the thin strip instead of the full panel.
    var isCompact = false
    /// The transcript strip is expanded over the answer.
    var isTranscriptExpanded = false
    var exposure = ShareExposure(displayCount: 1, isMirrored: false, displayName: "Display")
    var displayName = "Display"
    /// The card behind the exposure chip, with the share check, is open over the panel.
    var isShowingExposureDetails = false
    /// The card for naming a model, from "Other…" in the `…` menu's Model submenu, is open.
    var isChoosingModelName = false
    /// The card for showing the answers on another device, with its code, is open.
    var isShowingRemoteDetails = false
    /// More than one display is connected, so the panel has somewhere to move to.
    var canMoveToOtherDisplay = false
    /// The ask field should take keyboard focus as soon as it can: set when the Ask shortcut is
    /// pressed, and read by the field, which may only appear after the panel has expanded.
    var wantsAskFocus = false
    /// The compact strip shows its one-line question field, because a question is being typed.
    var isAskingInCompact = false
    /// What has been typed in the question field, kept here so the compact and full fields (only
    /// one of which exists at a time) and the Option-Return shortcut all read the same text.
    var askText = ""
    /// The camera toggle of the question field: the next question goes with a screenshot.
    var includesScreenshot = false
    /// How many lines the compact strip's answer row has, worked out by the window's controller (which
    /// sizes the strip to fit) and read by the strip, so both agree on how much text there is room for.
    var compactAnswerLayout = CompactAnswerLayout()
    /// How much taller the Ready card's title block is while a status shows under the field (dictation,
    /// a message, a rewrite waiting to be accepted), with the gap before it, as the card measured it.
    /// Zero when there is none. The window's height is fixed, so it has room for the status only
    /// while the controller adds this to it.
    var readyStatusHeight: CGFloat = 0

    @ObservationIgnored var onToggleCompact: () -> Void = {}
    @ObservationIgnored var onHide: () -> Void = {}
    @ObservationIgnored var onMoveToOtherDisplay: () -> Void = {}
    @ObservationIgnored var onGiveFocusBack: () -> Void = {}
    @ObservationIgnored var onSubmitAsk: (Bool) -> Void = { _ in }
    /// The question field gained or lost keyboard focus.
    @ObservationIgnored var onAskFocusChange: () -> Void = {}

    func toggleCompact() { onToggleCompact() }
    func hide() { onHide() }
    func moveToOtherDisplay() { onMoveToOtherDisplay() }
    /// Gives keyboard focus back to the app the user was in.
    func giveFocusBack() { onGiveFocusBack() }
    /// Sends what is in the question field, with a screenshot when `withScreenshot`.
    func submitAsk(withScreenshot: Bool) { onSubmitAsk(withScreenshot) }

    /// A question can be typed right now: in the full panel, or in the compact strip's own field.
    var isAsking: Bool { !isCompact || isAskingInCompact }

    // The card with the share check and the field for a model's name are drawn in the full panel
    // only. What opens them from the strip expands the panel first, so a click never does nothing.

    /// Opens the card behind the exposure chip, or closes it if it is open.
    func toggleExposureDetails() {
        if isCompact {
            expandFromCompact()
            isShowingExposureDetails = true
        } else {
            isShowingExposureDetails.toggle()
        }
    }

    /// Opens the share check's card.
    func showExposureDetails() {
        expandFromCompact()
        isShowingExposureDetails = true
    }

    /// Opens the card for showing the answers on another device.
    func showRemoteDetails() {
        expandFromCompact()
        isShowingRemoteDetails = true
    }

    /// Opens the field for naming a model.
    func chooseModelName() {
        expandFromCompact()
        isChoosingModelName = true
    }

    private func expandFromCompact() {
        if isCompact { toggleCompact() }
    }
}

/// How the compact strip's answer row is laid out: the lines it has, and whether the answer is
/// longer than that and cut.
struct CompactAnswerLayout: Equatable {
    var lines = PanelPlacement.compactAnswerMinimumLines
    var isCut = false
}
