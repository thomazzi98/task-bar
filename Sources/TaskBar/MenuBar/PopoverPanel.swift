import AppKit

/// The window that drops down from the menu bar icon.
///
/// It is a non-activating panel: it can show on hover and accept typing without making
/// TaskBar the active app, so whatever the user was working in keeps its focus state. The key
/// routing it shares with the meeting panel lives in `KeyRoutingPanel`.
final class PopoverPanel: KeyRoutingPanel {
    static let cornerRadius: CGFloat = 12

    init(contentSize: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView]
        )
        isMovable = false
        becomesKeyOnlyIfNeeded = false
    }

    override var contentCornerRadius: CGFloat { Self.cornerRadius }
}
