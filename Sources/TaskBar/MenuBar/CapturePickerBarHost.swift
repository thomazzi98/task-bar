import AppKit
import SwiftUI

/// Builds the control bar as a view: the SwiftUI bar on the app's popover material, rounded and with
/// a shadow, at the size its content asks for.
@MainActor
enum CapturePickerBarHost {
    static func make(model: CapturePickerModel) -> NSView {
        let hosting = TakesFirstClickHostingView(rootView: CapturePickerBar(model: model))
        // Asked for before anything is switched off: a hosting view told not to size itself reports
        // no size at all, and the bar would be placed with none.
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)

        let material = NSVisualEffectView(frame: hosting.frame)
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = CapturePickerBar.cornerRadius
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        material.layer?.borderWidth = 0.5
        material.layer?.borderColor = NSColor.separatorColor.cgColor
        material.addSubview(hosting)

        // The shadow goes on a view of its own: the material clips what is drawn outside it.
        let container = NSView(frame: hosting.frame)
        container.wantsLayer = true
        container.layer?.shadowColor = NSColor.black.cgColor
        container.layer?.shadowOpacity = 0.30
        container.layer?.shadowRadius = 14
        container.layer?.shadowOffset = CGSize(width: 0, height: -4)
        container.addSubview(material)
        return container
    }
}

/// A hosting view that takes the click that makes its window key, so that a button on the bar acts
/// on the first click even in a window the person has not clicked before.
final class TakesFirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
