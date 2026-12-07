import CoreGraphics
import Foundation

/// What the person has chosen so far in the screen recorder's picker, and every rule for changing it.
///
/// The overlay windows only translate what AppKit tells them into calls on this value (the pointer
/// moved, a button went down, a key was pressed) and draw what it describes, so the behaviour can be
/// tested here without a screen. Every point and rectangle is in the capture coordinate space (see
/// `CaptureTarget.swift`); a view converts at its own edge with `ScreenCoordinates`.
public struct CaptureSelection: Equatable, Sendable {
    /// What the person is choosing between.
    public enum Mode: String, CaseIterable, Codable, Sendable {
        /// The display under the pointer.
        case display
        /// The frontmost window under the pointer.
        case window
        /// A rectangle the person drags, then adjusts.
        case region
    }

    /// One of the eight places a region can be grabbed by.
    public enum Handle: CaseIterable, Sendable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

        var movesLeftEdge: Bool { self == .topLeft || self == .left || self == .bottomLeft }
        var movesRightEdge: Bool { self == .topRight || self == .right || self == .bottomRight }
        var movesTopEdge: Bool { self == .topLeft || self == .top || self == .topRight }
        var movesBottomEdge: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
    }

    /// What the picker keeps between two openings. The integration stores it; the picker takes it in
    /// and hands the updated value back.
    public struct Memory: Equatable, Sendable, Codable {
        public var mode: Mode
        public var region: RememberedRegion?

        public init(mode: Mode = .display, region: RememberedRegion? = nil) {
            self.mode = mode
            self.region = region
        }
    }

    /// The last rectangle, in the display's own points, as `CaptureTarget.region` states it.
    public struct RememberedRegion: Equatable, Sendable, Codable {
        public var displayID: UInt32
        public var rect: CGRect

        public init(displayID: UInt32, rect: CGRect) {
            self.displayID = displayID
            self.rect = rect
        }
    }

    /// What a key press or a button on the control bar asks for.
    public enum Command: Equatable, Sendable {
        case cancel
        /// Record what is selected, if anything is.
        case confirm
        case selectMode(Mode)
        case cycleMode(forward: Bool)
        /// Moves the region by a point in each direction given (`-1`, `0` or `1`), by ten when
        /// `isLarge`.
        case nudge(dx: Int, dy: Int, isLarge: Bool)
        /// The microphone switch, which the M key presses.
        case toggleMicrophone
        /// The Mac-audio switch, which the S key presses.
        case toggleSystemAudio

        /// Whether holding the key down keeps repeating it. Only the arrows do: a held Return, which
        /// is how the picker may well have been opened, must not record, and a held Escape, Tab or
        /// switch has nothing to gain from repeating.
        public var repeatsWhenHeld: Bool {
            if case .nudge = self { return true }
            return false
        }
    }

    /// What an event did to the picker as a whole.
    public enum Reaction: Equatable, Sendable {
        case none
        case cancelled
        case chosen(CaptureChoice)
    }

    /// The shape the pointer has over the overlay.
    public enum Cursor: Equatable, Sendable {
        case arrow
        case pointingHand
        case crosshair
        case openHand
        case closedHand
        case resize(Handle)
    }

    // MARK: Rules

    /// A region smaller than this on either side is not a region: drawing one that small discards it,
    /// and resizing stops here.
    public static let minimumRegionSide: CGFloat = 48
    /// A window smaller than this on either side is not offered: it is a helper, not something to record.
    public static let minimumWindowSide: CGFloat = 40
    /// How far a press may move and still be a click, and how far a drag has to move before it
    /// replaces the rectangle that is there.
    public static let clickSlop: CGFloat = 4
    /// How close to an edge of the region a press is a grab of that edge, on both sides of it. The
    /// eight handles are drawn at the corners and the middles, but the whole edge can be grabbed.
    public static let grabSlop: CGFloat = 7

    // MARK: State

    /// What was on screen when the picker opened, with the windows that are too small left out.
    public let candidates: CaptureCandidates
    public private(set) var mode: Mode
    public private(set) var capturesMicrophone: Bool
    public private(set) var capturesSystemAudio: Bool
    /// The last place the pointer was over the overlay. It does not change while the pointer is over
    /// the control bar, so that the window that was being pointed at is still the one when the person
    /// gets to the Record button.
    public private(set) var pointer: CGPoint?
    public private(set) var hoveredDisplayID: UInt32?
    public private(set) var hoveredWindowID: UInt32?

    var region: Region?
    var gesture: Gesture?

    struct Region: Equatable, Sendable {
        var displayID: UInt32
        var rect: CGRect

        var isUsable: Bool {
            rect.width >= CaptureSelection.minimumRegionSide && rect.height >= CaptureSelection.minimumRegionSide
        }
    }

    /// What a pressed mouse button is doing.
    enum Gesture: Equatable, Sendable {
        /// A press in Display or Window mode, which is a click if it is released where it began.
        case press(CGPoint)
        /// A new rectangle. Until the pointer moves a little it is only a press, and the old
        /// rectangle, if there is one, stays.
        case draw(displayID: UInt32, anchor: CGPoint, hasMoved: Bool)
        case move(origin: CGPoint, startRect: CGRect)
        case resize(Handle, origin: CGPoint, startRect: CGRect)
    }

    /// `pointer` is where the pointer is when the picker opens, so that something is selected from
    /// the start. Without it the primary display is.
    public init(
        candidates: CaptureCandidates,
        memory: Memory = Memory(),
        pointer: CGPoint? = nil,
        capturesMicrophone: Bool = true,
        capturesSystemAudio: Bool = true
    ) {
        var offered = candidates
        offered.windows = candidates.windows.filter {
            $0.frame.width >= Self.minimumWindowSide && $0.frame.height >= Self.minimumWindowSide
        }
        self.candidates = offered
        mode = memory.mode
        self.capturesMicrophone = capturesMicrophone
        self.capturesSystemAudio = capturesSystemAudio

        // The primary display (the one at the origin) when nothing says otherwise.
        hoveredDisplayID = (offered.displays.first { $0.frame.origin == .zero } ?? offered.displays.first)?.id
        if let pointer { pointerMoved(to: pointer) }

        // The last rectangle comes back only on a display that is still there and still holds it.
        if let remembered = memory.region,
           let display = offered.displays.first(where: { $0.id == remembered.displayID }),
           CGRect(origin: .zero, size: display.frame.size).contains(remembered.rect.standardized) {
            let restored = Region(
                displayID: display.id,
                rect: ScreenCoordinates.global(remembered.rect.standardized, in: display.frame)
            )
            if restored.isUsable { region = restored }
        }
    }

    // MARK: Reading

    public var hoveredDisplay: CaptureDisplay? {
        hoveredDisplayID.flatMap { id in candidates.displays.first { $0.id == id } }
    }

    public var hoveredWindow: CaptureWindow? {
        hoveredWindowID.flatMap { id in candidates.windows.first { $0.id == id } }
    }

    /// The rectangle of Region mode, in the capture space, while there is one (even a draft that is
    /// still being dragged out and may turn out too small).
    public var regionRect: CGRect? { region?.rect }

    public var regionDisplayID: UInt32? { region?.displayID }

    /// A mouse button is down and doing something to the region.
    public var isAdjustingRegion: Bool {
        switch gesture {
        case .draw(_, _, let hasMoved): hasMoved
        case .move, .resize: true
        case .press, nil: false
        }
    }

    /// What Return, the Record button or a click would record now, or nil when there is nothing.
    public var choice: CaptureChoice? {
        switch mode {
        case .display:
            guard let display = hoveredDisplay else { return nil }
            return makeChoice(.display(id: display.id), name: display.name)
        case .window:
            guard let window = hoveredWindow else { return nil }
            return makeChoice(.window(id: window.id), name: window.appName.isEmpty ? "Window" : window.appName)
        case .region:
            guard let region, region.isUsable,
                  let display = candidates.displays.first(where: { $0.id == region.displayID })
            else { return nil }
            let rect = ScreenCoordinates.local(region.rect, in: display.frame)
            return makeChoice(.region(displayID: display.id, rect: rect), name: "Region")
        }
    }

    /// Why Record cannot be pressed yet, or nil when it can.
    public var recordBlockedReason: String? {
        if candidates.displays.isEmpty { return "There is no display to record." }
        if isAdjustingRegion { return "Let go of the mouse button first." }
        guard choice == nil else { return nil }
        switch mode {
        case .display: return "Point at a display first."
        case .window: return "Point at a window first."
        case .region: return "Drag on the screen to choose an area first."
        }
    }

    public var canRecord: Bool { recordBlockedReason == nil }

    /// What to keep for the next opening: the mode, and the rectangle if it is a real one.
    public var memory: Memory {
        var remembered = Memory(mode: mode)
        if let region, region.isUsable, let display = candidates.displays.first(where: { $0.id == region.displayID }) {
            remembered.region = RememberedRegion(
                displayID: display.id, rect: ScreenCoordinates.local(region.rect, in: display.frame)
            )
        }
        return remembered
    }

    private func makeChoice(_ target: CaptureTarget, name: String) -> CaptureChoice {
        CaptureChoice(
            target: target, name: name,
            capturesSystemAudio: capturesSystemAudio, capturesMicrophone: capturesMicrophone
        )
    }

    // MARK: Toggles

    public mutating func toggleMicrophone() {
        capturesMicrophone.toggle()
    }

    public mutating func toggleSystemAudio() {
        capturesSystemAudio.toggle()
    }

    // MARK: Pointer

    /// The pointer moved over the overlay, or, with nil, over the control bar. Over the bar nothing
    /// changes: the person is on the way to a button, and what they were pointing at stays selected.
    public mutating func pointerMoved(to point: CGPoint?) {
        guard let point else { return }
        pointer = point
        if let display = ScreenCoordinates.display(at: point, in: candidates.displays) { hoveredDisplayID = display.id }
        hoveredWindowID = candidates.windows.first { $0.frame.contains(point) }?.id
    }

    public mutating func mouseDown(at point: CGPoint) {
        pointerMoved(to: point)
        switch mode {
        case .display, .window: gesture = .press(point)
        case .region: beginRegionGesture(at: point)
        }
    }

    public mutating func mouseDragged(to point: CGPoint) {
        pointerMoved(to: point)
        continueRegionGesture(to: point)
    }

    /// A press that is released where it began is a click, which in Display and Window mode records
    /// what is under it. In Region mode nothing starts on release: the rectangle is adjusted first.
    public mutating func mouseUp(at point: CGPoint) -> Reaction {
        pointerMoved(to: point)
        defer { gesture = nil }
        switch gesture {
        case .press(let origin):
            guard Self.distance(origin, point) <= Self.clickSlop, let choice else { return .none }
            return .chosen(choice)
        case .draw(_, _, let hasMoved):
            // A rectangle that is too small is not a region: it goes, and the one it replaced with it.
            if hasMoved, let region, !region.isUsable { self.region = nil }
            return .none
        case .move, .resize, nil:
            return .none
        }
    }

    // MARK: Commands

    public mutating func perform(_ command: Command) -> Reaction {
        switch command {
        case .cancel:
            return .cancelled
        case .confirm:
            guard canRecord, let choice else { return .none }
            return .chosen(choice)
        case .selectMode(let newMode):
            setMode(newMode)
            return .none
        case .cycleMode(let forward):
            let all = Mode.allCases
            let index = all.firstIndex(of: mode) ?? 0
            setMode(all[(index + (forward ? 1 : all.count - 1)) % all.count])
            return .none
        case .nudge(let dx, let dy, let isLarge):
            nudgeRegion(dx: dx, dy: dy, isLarge: isLarge)
            return .none
        case .toggleMicrophone:
            toggleMicrophone()
            return .none
        case .toggleSystemAudio:
            toggleSystemAudio()
            return .none
        }
    }

    /// Whether the displays that are connected now are the ones the picker was opened over: the
    /// same displays, in the same places and of the same size. A change that leaves them so (the
    /// system reports one when a display wakes, or a colour profile changes) is not a reason to
    /// close it.
    public static func displaysDiffer(_ opened: [CaptureDisplay], _ now: [CaptureDisplay]) -> Bool {
        func layout(_ displays: [CaptureDisplay]) -> [UInt32: CGRect] {
            Dictionary(displays.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
        }
        return layout(opened) != layout(now) || opened.count != now.count
    }

    private mutating func setMode(_ newMode: Mode) {
        guard newMode != mode else { return }
        // A change of mode in the middle of a drag would leave the drag acting on something that is
        // no longer shown.
        gesture = nil
        mode = newMode
    }

    // MARK: Geometry

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    static func rounded(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x.rounded(), y: point.y.rounded())
    }

    /// `rect` moved, without changing its size, so that it lies inside `bounds`.
    static func moved(_ rect: CGRect, inside bounds: CGRect) -> CGRect {
        let x = max(bounds.minX, min(rect.minX, bounds.maxX - rect.width))
        let y = max(bounds.minY, min(rect.minY, bounds.maxY - rect.height))
        return CGRect(x: x, y: y, width: rect.width, height: rect.height)
    }
}
