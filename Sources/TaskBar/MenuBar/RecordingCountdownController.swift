import AppKit
import Observation
import SwiftUI
import TaskBarCore

/// What the countdown's window shows.
@MainActor
@Observable
final class RecordingCountdownModel {
    var remaining = 0
}

/// The small number that counts down in the middle of a display before a screen recording starts.
///
/// It is a window that takes nothing from the person: it does not become key and does not activate
/// TaskBar, the pointer goes through it, and it is not part of the recording because it is closed,
/// and the window server given a moment to let go of it, before the recorder starts. It exists only
/// for the seconds the countdown lasts, and nothing of it is left after: no window, no timer.
@MainActor
final class RecordingCountdownController {
    private var panel: NSPanel?
    private let model = RecordingCountdownModel()

    /// The size of the badge, in points. Small on purpose.
    static let side: CGFloat = 132

    /// Whether the window is on screen now.
    var isShown: Bool { panel?.isVisible == true }

    /// The window took the keyboard. It must never: a developer command checks.
    var isKey: Bool { panel?.isKeyWindow == true }

    /// The window server's number for the window while it is shown, for a developer command to look
    /// for it in the window list.
    var windowNumber: Int? { isShown ? panel?.windowNumber : nil }

    /// The frame the window has, in the capture coordinate space, for a developer command to check
    /// that it sits in the middle of the display it was asked for.
    var captureFrame: CGRect? {
        guard let panel, let primaryHeight = ScreenCoordinates.primaryHeight(ofAppKitFrames: NSScreen.screens.map(\.frame)) else { return nil }
        return ScreenCoordinates.capture(fromAppKit: panel.frame, primaryHeight: primaryHeight)
    }

    /// Shows the number on `display`, or on the main display when there is none to say.
    func show(remaining: Int, on display: CaptureDisplay?) {
        model.remaining = remaining
        if let panel {
            panel.setAccessibilityLabel(RecordingCountdown.accessibilityLabel(remaining: remaining))
            return
        }
        let panel = makePanel()
        place(panel, on: display)
        panel.setAccessibilityLabel(RecordingCountdown.accessibilityLabel(remaining: remaining))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func update(remaining: Int) {
        model.remaining = remaining
        panel?.setAccessibilityLabel(RecordingCountdown.accessibilityLabel(remaining: remaining))
    }

    /// Takes the window away and lets go of it.
    func close() {
        guard let panel else { return }
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
        self.panel = nil
    }

    /// Where a window is, in the capture space, or nil when the window server does not know it.
    static func frame(ofWindow id: UInt32) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(id)) as? [[String: Any]],
              let bounds = list.first?[kCGWindowBounds as String] as? NSDictionary
        else { return nil }
        return CGRect(dictionaryRepresentation: bounds as CFDictionary)
    }

    /// Whether the window server lists `number` as showing on a display now.
    static func isListedOnScreen(_ number: Int) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        return list.contains { ($0[kCGWindowNumber as String] as? Int) == number }
    }

    // MARK: The window

    private func makePanel() -> NSPanel {
        let side = Self.side
        let panel = CountdownPanel(
            contentRect: NSRect(x: 0, y: 0, width: side, height: side),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        // Above the menu bar and over full-screen apps, like the picker that came before it.
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        // The pointer goes through it: nothing is clicked by mistake while the person gets ready.
        panel.ignoresMouseEvents = true
        // Legacy screen sharing honours this. ScreenCaptureKit does not, which is why the window is
        // also gone before the recorder starts, and TaskBar's own windows are left out of a display
        // recording unless Settings says otherwise.
        panel.sharingType = .none
        panel.title = "Screen recording countdown"
        let hosting = NSHostingView(rootView: RecordingCountdownBadge(model: model))
        hosting.frame = NSRect(x: 0, y: 0, width: side, height: side)
        panel.contentView = hosting
        return panel
    }

    private func place(_ panel: NSPanel, on display: CaptureDisplay?) {
        let screens = NSScreen.screens
        let frame: NSRect
        if let display, let primaryHeight = ScreenCoordinates.primaryHeight(ofAppKitFrames: screens.map(\.frame)) {
            frame = ScreenCoordinates.appKit(fromCapture: display.frame, primaryHeight: primaryHeight)
        } else {
            frame = (screens.first ?? NSScreen.main)?.frame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        }
        let side = Self.side
        panel.setFrame(
            NSRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side), display: false
        )
    }
}

/// A panel that never takes the keyboard and never makes TaskBar the active app.
private final class CountdownPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// The number, in a plain rounded square in the system's own material: monochrome, never red, and
/// nothing that moves.
struct RecordingCountdownBadge: View {
    let model: RecordingCountdownModel

    var body: some View {
        Text("\(model.remaining)")
            .font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(.primary)
            .frame(width: RecordingCountdownController.side, height: RecordingCountdownController.side)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(RecordingCountdown.accessibilityLabel(remaining: model.remaining))
    }
}
