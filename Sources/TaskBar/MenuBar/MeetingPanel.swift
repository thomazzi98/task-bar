import AppKit
import Observation
import TaskBarCore

/// The floating window the user watches during a call: a second non-activating panel, resizable
/// and draggable by its header, that never takes keyboard focus unless asked to.
final class MeetingPanel: KeyRoutingPanel {
    /// Called for every mouse press inside the panel, before it is handled.
    var onMouseDown: (() -> Void)?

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
    /// More than one display is connected, so the panel has somewhere to move to.
    var canMoveToOtherDisplay = false
    /// The ask field should take keyboard focus as soon as it can: set when the Ask shortcut is
    /// pressed, and read by the field, which may only appear after the panel has expanded.
    var wantsAskFocus = false

    @ObservationIgnored var onToggleCompact: () -> Void = {}
    @ObservationIgnored var onHide: () -> Void = {}
    @ObservationIgnored var onMoveToOtherDisplay: () -> Void = {}
    @ObservationIgnored var onGiveFocusBack: () -> Void = {}

    func toggleCompact() { onToggleCompact() }
    func hide() { onHide() }
    func moveToOtherDisplay() { onMoveToOtherDisplay() }
    /// Gives keyboard focus back to the app the user was in.
    func giveFocusBack() { onGiveFocusBack() }
}
