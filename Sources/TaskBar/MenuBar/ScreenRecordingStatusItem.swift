import AppKit
import TaskBarCore

/// The small icon next to TaskBar's that says the screen is being recorded, and that a click on it
/// stops the recording.
///
/// It exists only while a recording runs or its file is being finished, and is gone the rest of
/// the time: nothing of it is left in the menu bar, and nothing of it polls. It is a separate icon
/// because TaskBar's own keeps opening the popover and showing the meeting, which the person asked
/// not to be in the way. It is monochrome and never red: a recording of the screen is often shared,
/// and a red mark draws eyes during a share.
@MainActor
final class ScreenRecordingStatusItem {
    private var statusItem: NSStatusItem?
    /// A click on the icon. Left or right: it has one thing to do.
    var onClick: (@MainActor () -> Void)?

    /// Whether the icon is in the menu bar.
    var isShown: Bool { statusItem != nil }

    /// What a developer command checks of the icon: that its window is showing, and that its picture
    /// is a template, which the menu bar draws in its own colour and never red.
    var isWindowVisible: Bool { statusItem?.button?.window?.isVisible == true }
    var isTemplateImage: Bool { statusItem?.button?.image?.isTemplate == true }
    private(set) var symbolName: String?

    /// Shows the icon for the phase, or takes it away: the stop symbol while recording, a different
    /// and disabled one while the file is finished.
    func update(for phase: ScreenRecordingPhase) {
        guard phase.showsStopControl else {
            remove()
            return
        }
        let item = statusItem ?? makeItem()
        statusItem = item
        guard let button = item.button else { return }
        button.image = Self.image(for: phase)
        symbolName = phase.stopSymbol
        button.isEnabled = phase.stopControlIsEnabled
        let help = phase.stopControlIsEnabled ? ScreenRecordingLabels.stopIconHelp : ScreenRecordingLabels.finishingIconHelp
        button.toolTip = help
        button.setAccessibilityLabel(help)
    }

    func remove() {
        guard let statusItem else { return }
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
        symbolName = nil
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

    @objc private func clicked(_ sender: Any?) {
        onClick?()
    }

    private static func image(for phase: ScreenRecordingPhase) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let help = phase.stopControlIsEnabled ? ScreenRecordingLabels.stopIconHelp : ScreenRecordingLabels.finishingIconHelp
        let image = NSImage(systemSymbolName: phase.stopSymbol, accessibilityDescription: help)?
            .withSymbolConfiguration(configuration)
        // A template: the menu bar draws it in its own colour, light or dark, never in ours.
        image?.isTemplate = true
        return image
    }
}
