import AppKit
import TaskBarCore

/// The small icon next to TaskBar's that says the screen is being recorded, and that a click on it
/// stops the recording.
///
/// It exists only while a recording runs or its file is being finished, and is gone the rest of
/// the time: nothing of it is left in the menu bar, and nothing of it polls. It is a separate icon
/// because TaskBar's own keeps opening the popover and showing the meeting, which the person asked
/// not to be in the way. It is monochrome and never red: a recording of the screen is often shared,
/// and a red mark draws eyes during a share. While the recording is paused it has another shape,
/// still monochrome and still, and a left click still stops: pause and resume are in the menu a
/// right click opens.
@MainActor
final class ScreenRecordingStatusItem {
    private var statusItem: NSStatusItem?
    /// A left click on the icon: it stops the recording, paused or not.
    var onClick: (@MainActor () -> Void)?
    /// Pause or resume, from the menu a right click opens.
    var onPauseToggle: (@MainActor () -> Void)?
    /// What has been recorded so far, for the menu's Stop entry. Read when the menu opens: nothing
    /// ticks for it.
    var elapsed: (@MainActor () -> TimeInterval)?
    /// Told once after the icon was made, when its window exists, whether it is on a screen. A menu
    /// bar with no room for it (a crowded one, the notch) puts it where nobody can see it, and the
    /// recording must not be invisible then. Told `true` again when the icon goes away.
    var onPlacement: (@MainActor (_ isOnScreen: Bool) -> Void)?
    private var placementTask: Task<Void, Never>?
    private(set) var phase = ScreenRecordingPhase.idle

    /// Whether the icon is in the menu bar.
    var isShown: Bool { statusItem != nil }

    /// What a developer command checks of the icon: that its window is showing, and that its picture
    /// is a template, which the menu bar draws in its own colour and never red.
    var isWindowVisible: Bool { statusItem?.button?.window?.isVisible == true }

    /// The icon's window is within a screen. False while there is no window yet, and for an item the
    /// menu bar had no room for, whose window is kept off every screen.
    var isOnScreen: Bool {
        guard let window = statusItem?.button?.window, window.isVisible else { return false }
        return window.screen != nil || NSScreen.screens.contains { $0.frame.intersects(window.frame) }
    }
    var isTemplateImage: Bool { statusItem?.button?.image?.isTemplate == true }
    private(set) var symbolName: String?
    /// The tooltip the icon has now, for a developer command to check.
    var toolTip: String? { statusItem?.button?.toolTip }
    /// What a screen reader says of the icon now.
    var accessibilityLabel: String? { statusItem?.button?.accessibilityLabel() }
    /// The icon's window as the window server lists it (the origin at the top left of the main
    /// display), for a developer command to tell it from the other windows of the menu bar.
    var windowBounds: CGRect? {
        guard let frame = statusItem?.button?.window?.frame, let main = NSScreen.screens.first else { return nil }
        return CGRect(x: frame.minX, y: main.frame.height - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Shows the icon for the phase, or takes it away: the stop symbol while recording, another one
    /// while it is paused, and a disabled one while the file is finished.
    func update(for phase: ScreenRecordingPhase) {
        self.phase = phase
        guard phase.showsStopControl else {
            remove()
            return
        }
        let isNew = statusItem == nil
        let item = statusItem ?? makeItem()
        statusItem = item
        if isNew { checkPlacementOnALaterTurn() }
        guard let button = item.button else { return }
        button.image = Self.image(for: phase)
        symbolName = phase.stopSymbol
        button.isEnabled = phase.stopControlIsEnabled
        let help = ScreenRecordingLabels.iconHelp(for: phase)
        button.toolTip = help
        button.setAccessibilityLabel(help)
    }

    func remove() {
        placementTask?.cancel()
        placementTask = nil
        guard let statusItem else { return }
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
        symbolName = nil
        onPlacement?(true)
    }

    /// The window is made and placed by the system after the item exists, not with it (right after, it
    /// is a few points wide and has no screen): it is looked at once, a moment later, and looked at
    /// again if it was not there, and never polled. Only the second look says it is out of sight.
    private func checkPlacementOnALaterTurn() {
        placementTask?.cancel()
        placementTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, statusItem != nil else { return }
            if !isOnScreen {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, statusItem != nil else { return }
            }
            onPlacement?(isOnScreen)
        }
    }

    /// Does what a click does, without a pointer: for a developer command, which cannot click.
    func performClick() {
        statusItem?.button?.performClick(nil)
    }

    private func makeItem() -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        return item
    }

    /// A left click stops, which is what the person asked of this icon. A right click, or a click with
    /// Control, opens the rest: pause or resume, and stop.
    @objc private func clicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            onClick?()
        }
    }

    /// What a right click offers now.
    var menuEntries: [ScreenRecordingLabels.IconMenuEntry] {
        ScreenRecordingLabels.iconMenu(for: phase, elapsed: elapsed?() ?? 0)
    }

    func makeMenu() -> NSMenu? {
        let entries = menuEntries
        guard !entries.isEmpty else { return nil }
        let menu = NSMenu()
        for entry in entries {
            menu.addItem(IconMenuItem(title: entry.title) { [weak self] in
                switch entry.action {
                case .pauseOrResume: self?.onPauseToggle?()
                case .stop: self?.onClick?()
                }
            })
        }
        return menu
    }

    private func showMenu() {
        guard let statusItem, let menu = makeMenu() else { return }
        // The way the main icon shows its own: the menu is set for this one click and taken away
        // after, so that a left click goes on being a click.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private static func image(for phase: ScreenRecordingPhase) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let help = ScreenRecordingLabels.iconHelp(for: phase)
        let image = NSImage(systemSymbolName: phase.stopSymbol, accessibilityDescription: help)?
            .withSymbolConfiguration(configuration)
        // A template: the menu bar draws it in its own colour, light or dark, never in ours.
        image?.isTemplate = true
        return image
    }
}

/// A menu item that runs a closure.
private final class IconMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func run() {
        handler()
    }
}
