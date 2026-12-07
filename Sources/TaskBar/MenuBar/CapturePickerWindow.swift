import AppKit
import TaskBarCore

/// One of the borderless windows the picker covers a display with.
///
/// It is a non-activating panel that still becomes key, so it takes the mouse and the keyboard
/// without making TaskBar the active application: the app the person was in stays frontmost, because
/// its windows are what is being chosen.
final class CapturePickerWindow: NSPanel {
    /// Called for every key press before anything in the window sees it, so that a button on the bar
    /// that was clicked last cannot keep Return or Tab for itself. Return `true` when handled.
    var onKeyDown: ((NSEvent) -> Bool)?

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        // Above the menu bar and the Dock, and over full-screen apps on every Space.
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Screen recording picker"
        // Legacy screen sharing honours this, so that the dim does not appear on a shared screen
        // while a person is choosing. ScreenCaptureKit ignores it, which is why the recorder leaves
        // TaskBar's windows out itself.
        sharingType = .none
        // A drag that begins on the dim is a region, never a move of the window; and the pointer is
        // followed over every display, key or not.
        isMovable = false
        acceptsMouseMovedEvents = true
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// A key that nothing in the picker answers does nothing, and does not beep: the system sound
    /// would only say that something went wrong.
    override func noResponder(for eventSelector: Selector) {}

    /// A borderless window may cover the menu bar only if nothing moves it out from under it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyDown?(event) == true { return }
        super.sendEvent(event)
    }
}

/// The view that fills a picker window: it dims the display, clears the selection and draws what
/// belongs to it, and turns the mouse into calls on the model. It decides nothing.
///
/// It is flipped, so that a point in it is a point in the display's own coordinates, the origin at
/// the top-left, which is how `CaptureSelection.Overlay` states everything.
final class CapturePickerOverlayView: NSView {
    private let display: CaptureDisplay
    private let model: CapturePickerModel
    /// The control bar, when this display has it.
    private var barView: NSView?
    /// What was last drawn, so that a pointer move that changes nothing here costs nothing, and one
    /// that does repaints only the part that changed: a 5K display is a lot of pixels to redo for
    /// every mouse event.
    private var drawn: CaptureSelection.Overlay?

    init(display: CaptureDisplay, model: CapturePickerModel) {
        self.display = display
        self.model = model
        super.init(frame: NSRect(origin: .zero, size: display.frame.size))
        // Drawn into a layer that starts clear each time, so that the dim never builds up.
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Choose what to record")
        setAccessibilityHelp("Press 1, 2 or 3 to choose a display, a window or a region, M and S to switch the microphone and the sound, Return to record and Escape to cancel.")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// The click that makes this display's window key is also a click on what is under it.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func installBar(_ bar: NSView, bottomInset: CGFloat) {
        let frame = CapturePickerLayout.barFrame(size: bar.frame.size, displaySize: display.frame.size, bottomInset: bottomInset)
        bar.frame = frame
        addSubview(bar)
        barView = bar
    }

    // MARK: Drawing

    /// Repaints what the selection changed on this display.
    func refresh() {
        let overlay = model.selection.overlay(for: display.id)
        guard overlay != drawn else { return }
        let dirty = Self.footprint(of: drawn, in: bounds).union(Self.footprint(of: overlay, in: bounds))
        drawn = overlay
        if !dirty.isNull { setNeedsDisplay(dirty) }
    }

    /// Everything an overlay draws, with room for the border and the handles.
    private static func footprint(of overlay: CaptureSelection.Overlay?, in bounds: CGRect) -> CGRect {
        guard let overlay else { return .null }
        var footprint = overlay.clear?.insetBy(dx: -16, dy: -16) ?? .null
        if let label = overlay.sizeLabel { footprint = footprint.union(sizeLabelFrame(label, in: bounds).insetBy(dx: -4, dy: -4)) }
        return footprint.intersection(bounds)
    }

    override func draw(_ dirtyRect: NSRect) {
        let overlay = drawn ?? model.selection.overlay(for: display.id)
        drawn = overlay
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let accent = NSColor.controlAccentColor

        let dim = NSBezierPath(rect: bounds)
        if let clear = overlay.clear {
            dim.appendRect(clear)
            dim.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(highContrast ? 0.52 : 0.30).setFill()
        dim.fill()
        if let clear = overlay.clear {
            // Not quite clear: the window server lets a click through a pixel that is fully
            // transparent, and the selection has to take the click like the rest of the screen.
            NSColor.black.withAlphaComponent(0.01).setFill()
            clear.fill()
            drawBorder(around: clear, accent: accent, highContrast: highContrast)
        }

        for mark in overlay.handles { drawHandle(at: mark.center, accent: accent, highContrast: highContrast) }
        if let caption = overlay.caption, let clear = overlay.clear, clear.width > 120, clear.height > 60 {
            drawPill(caption, centredAt: CGPoint(x: clear.midX, y: clear.midY), font: .systemFont(ofSize: 13, weight: .medium))
        }
        if let label = overlay.sizeLabel { drawSize(label) }
    }

    private func drawBorder(around clear: CGRect, accent: NSColor, highContrast: Bool) {
        let width: CGFloat = highContrast ? 3 : 2
        // The display's own border goes inside it, where it can be seen; a window's and a region's
        // go around, so that the line is not drawn over what is chosen.
        let outline = model.selection.mode == .display ? clear.insetBy(dx: width / 2, dy: width / 2) : clear.insetBy(dx: -width / 2, dy: -width / 2)
        if highContrast {
            NSColor.white.setStroke()
            let halo = NSBezierPath(rect: outline.insetBy(dx: -width, dy: -width))
            halo.lineWidth = 1
            halo.stroke()
        }
        accent.setStroke()
        let border = NSBezierPath(rect: outline)
        border.lineWidth = width
        border.stroke()
    }

    private func drawHandle(at center: CGPoint, accent: NSColor, highContrast: Bool) {
        let radius: CGFloat = 5.5
        let circle = NSBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        NSColor.white.setFill()
        circle.fill()
        NSGraphicsContext.restoreGraphicsState()
        (highContrast ? NSColor.black : accent).setStroke()
        circle.lineWidth = highContrast ? 2 : 1.5
        circle.stroke()
    }

    /// Where the label of the region's size goes: outside the rectangle's top-left corner, above it
    /// or under it, or inside when there is no room outside.
    private static func sizeLabelFrame(_ label: CaptureSelection.SizeLabel, in bounds: CGRect) -> CGRect {
        let size = pillSize(for: label.text, font: sizeFont)
        let gap: CGFloat = 6
        let region = label.region
        var origin: CGPoint
        switch label.placement {
        case .above: origin = CGPoint(x: region.minX, y: region.minY - gap - size.height)
        case .below: origin = CGPoint(x: region.minX, y: region.maxY + gap)
        case .inside: origin = CGPoint(x: region.minX + gap, y: region.minY + gap)
        }
        // Not past the right edge of the display, for a region that starts at the far right.
        origin.x = min(origin.x, bounds.maxX - size.width - 4)
        return CGRect(origin: origin, size: size)
    }

    private static let sizeFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

    private func drawSize(_ label: CaptureSelection.SizeLabel) {
        let frame = Self.sizeLabelFrame(label, in: bounds)
        drawPill(label.text, centredAt: CGPoint(x: frame.midX, y: frame.midY), font: Self.sizeFont)
    }

    private static func pillSize(for text: String, font: NSFont) -> CGSize {
        let text = (text as NSString).size(withAttributes: [.font: font])
        return CGSize(width: ceil(text.width) + 18, height: ceil(text.height) + 8)
    }

    private func drawPill(_ text: String, centredAt center: CGPoint, font: NSFont) {
        let size = Self.pillSize(for: text, font: font)
        let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: rect, xRadius: size.height / 2, yRadius: size.height / 2).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let textSize = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(
            at: CGPoint(x: rect.midX - textSize.width / 2, y: rect.midY - textSize.height / 2), withAttributes: attributes
        )
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        // Always active: the application is not, and the pointer has to be followed regardless.
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    /// The event's position in the capture space, or nil over the control bar.
    private func capturePoint(of event: NSEvent) -> CGPoint? {
        let local = convert(event.locationInWindow, from: nil)
        if let barView, barView.frame.contains(local) { return nil }
        return ScreenCoordinates.global(local, in: display.frame)
    }

    private func updateCursor(overBar: Bool) {
        (overBar ? NSCursor.arrow : Self.cursor(for: model.selection.cursor)).set()
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(overBar: capturePoint(of: event) == nil)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = capturePoint(of: event)
        model.pointerMoved(to: point)
        updateCursor(overBar: point == nil)
    }

    override func mouseDown(with event: NSEvent) {
        // The bar is a view of this one: a click on its background arrives here, and is not a click
        // on the screen.
        guard let point = capturePoint(of: event) else { return }
        // A click always takes the keyboard for this display's window: whatever else was key a
        // moment ago (the popover going away, another application) has no claim to it now.
        window?.makeKey()
        window?.makeFirstResponder(self)
        model.mouseDown(at: point)
        updateCursor(overBar: false)
    }

    override func mouseDragged(with event: NSEvent) {
        // A drag keeps going to the view it began in, over the bar too: a region may run under it.
        let local = convert(event.locationInWindow, from: nil)
        model.mouseDragged(to: ScreenCoordinates.global(local, in: display.frame))
        updateCursor(overBar: false)
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        model.mouseUp(at: ScreenCoordinates.global(local, in: display.frame))
        updateCursor(overBar: capturePoint(of: event) == nil)
    }

    /// Keys are handled by the window, ahead of the views. What reaches here has no meaning, and the
    /// system beep for it would only say that something went wrong.
    override func keyDown(with event: NSEvent) {}

    // MARK: Cursors

    static func cursor(for cursor: CaptureSelection.Cursor) -> NSCursor {
        switch cursor {
        case .arrow: return .arrow
        case .pointingHand: return .pointingHand
        case .crosshair: return .crosshair
        case .openHand: return .openHand
        case .closedHand: return .closedHand
        case .resize(let handle): return resizeCursor(for: handle)
        }
    }

    private static func resizeCursor(for handle: CaptureSelection.Handle) -> NSCursor {
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition = switch handle {
            case .top: .top
            case .bottom: .bottom
            case .left: .left
            case .right: .right
            case .topLeft: .topLeft
            case .topRight: .topRight
            case .bottomLeft: .bottomLeft
            case .bottomRight: .bottomRight
            }
            return .frameResize(position: position, directions: .all)
        }
        // Before macOS 15 there is no public diagonal cursor: the crosshair stands in for the corners.
        switch handle {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        default: return .crosshair
        }
    }
}
