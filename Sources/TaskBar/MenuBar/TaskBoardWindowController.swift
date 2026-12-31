import AppKit
import SwiftUI

/// The task board's own window. The popover is too narrow for three columns, and a board is
/// something to sit and think in, so it is an ordinary window: resizable, not floating, and it
/// stays until it is closed.
@MainActor
final class TaskBoardWindowController: NSObject, NSWindowDelegate {
    static let defaultSize = NSSize(width: 1080, height: 680)
    private static let minimumSize = NSSize(width: 760, height: 460)

    private var window: TaskBoardWindow?
    private let content: () -> AnyView
    /// Escape and the ⌘ keys, as in the popover.
    var onCommandKey: ((String) -> Bool)?
    var onEscape: (() -> Bool)?
    var onClose: (() -> Void)?

    init(content: @escaping () -> AnyView) {
        self.content = content
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
        // Nothing is held while the board is closed.
        window?.delegate = nil
        window?.contentView = nil
        window = nil
    }

    private func makeWindow() -> TaskBoardWindow {
        let window = TaskBoardWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable]
        )
        window.title = "Task Board"
        window.contentMinSize = Self.minimumSize
        let hosting = NSHostingView(rootView: content())
        hosting.sizingOptions = []
        window.contentView = hosting
        window.center()
        window.setFrameAutosaveName("TaskBoard")
        window.delegate = self
        window.onEscape = { [weak self] in self?.onEscape?() ?? false }
        window.onCommandKey = { [weak self, weak window] key in
            if key == "w" {
                window?.performClose(nil)
                return true
            }
            return self?.onCommandKey?(key) ?? false
        }
        return window
    }
}

/// An ordinary window that still routes the editing keys, which an app without a menu bar loses.
private final class TaskBoardWindow: KeyRoutingPanel {
    override init(contentRect: NSRect, styleMask: NSWindow.StyleMask) {
        super.init(contentRect: contentRect, styleMask: styleMask)
        isFloatingPanel = false
        level = .normal
        collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        isOpaque = true
        backgroundColor = .windowBackgroundColor
    }

    override var canBecomeMain: Bool { true }
}
