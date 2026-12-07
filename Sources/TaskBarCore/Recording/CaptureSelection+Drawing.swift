import CoreGraphics
import Foundation

// What the overlay draws. The views never decide anything: they ask for this and paint it, in each
// display's own points with the origin at its top-left corner.

extension CaptureSelection {
    /// What one display's overlay shows.
    public struct Overlay: Equatable, Sendable {
        /// The part that is not dimmed: the selection, clipped to this display. Nil dims the whole
        /// display, which is what a display that is not selected looks like.
        public var clear: CGRect?
        /// Where the eight handles are, in Region mode once there is a rectangle to adjust.
        public var handles: [HandleMark]
        public var sizeLabel: SizeLabel?
        /// Names what is selected, in the middle of the clear area: the display, or the window's
        /// application. With several displays dimmed alike, or a window shown whole where others
        /// cover it, the picture alone does not say which one will be recorded.
        public var caption: String?

        public init(clear: CGRect? = nil, handles: [HandleMark] = [], sizeLabel: SizeLabel? = nil, caption: String? = nil) {
            self.clear = clear
            self.handles = handles
            self.sizeLabel = sizeLabel
            self.caption = caption
        }
    }

    public struct HandleMark: Equatable, Sendable {
        public var handle: Handle
        public var center: CGPoint

        public init(handle: Handle, center: CGPoint) {
            self.handle = handle
            self.center = center
        }
    }

    /// The size of the region in points, such as `1280 × 720 pt`, to be set beside it.
    public struct SizeLabel: Equatable, Sendable {
        public enum Placement: Equatable, Sendable {
            /// Above the rectangle's top-left corner, outside it.
            case above
            /// Under the rectangle's bottom-left corner, outside it, when there is no room above.
            case below
            /// Inside its top-left corner, when the rectangle fills the display's height.
            case inside
        }

        public var text: String
        /// The region it describes, in this display's points.
        public var region: CGRect
        public var placement: Placement

        public init(text: String, region: CGRect, placement: Placement) {
            self.text = text
            self.region = region
            self.placement = placement
        }
    }

    /// How much room a label needs above or under the region to sit outside it.
    public static let sizeLabelRoom: CGFloat = 30

    /// What the overlay of the display `displayID` shows now.
    public func overlay(for displayID: UInt32) -> Overlay {
        guard let display = candidates.displays.first(where: { $0.id == displayID }) else { return Overlay() }
        let frame = display.frame

        switch mode {
        case .display:
            guard hoveredDisplayID == displayID else { return Overlay() }
            return Overlay(clear: CGRect(origin: .zero, size: frame.size), caption: display.name)

        case .window:
            // The whole frame, even where another window covers it: a window recording is whole.
            guard let window = hoveredWindow else { return Overlay() }
            let visible = window.frame.intersection(frame)
            guard !visible.isNull, visible.width > 0, visible.height > 0 else { return Overlay() }
            return Overlay(clear: ScreenCoordinates.local(visible, in: frame), caption: window.appName.isEmpty ? "Window" : window.appName)

        case .region:
            guard let region, region.displayID == displayID else { return Overlay() }
            let rect = ScreenCoordinates.local(region.rect, in: frame)
            // Handles come after the drag that draws the rectangle, not during it.
            let showsHandles: Bool = switch gesture {
            case .draw(_, _, let hasMoved): !hasMoved && region.isUsable
            default: region.isUsable
            }
            return Overlay(
                clear: rect,
                handles: showsHandles ? Handle.allCases.map {
                    HandleMark(handle: $0, center: Self.position(of: $0, on: rect))
                } : [],
                sizeLabel: SizeLabel(
                    // With its unit: the area is in points, which is not the size of the video, and a
                    // Retina display records twice as many pixels.
                    text: "\(Int(rect.width)) \u{00D7} \(Int(rect.height)) pt",
                    region: rect,
                    placement: Self.labelPlacement(for: rect, in: CGRect(origin: .zero, size: frame.size))
                )
            )
        }
    }

    /// Above the rectangle if there is room, else under it, else inside.
    static func labelPlacement(for rect: CGRect, in display: CGRect) -> SizeLabel.Placement {
        if rect.minY - display.minY >= sizeLabelRoom { return .above }
        if display.maxY - rect.maxY >= sizeLabelRoom { return .below }
        return .inside
    }

    /// The shape of the pointer where it is now.
    public var cursor: Cursor {
        switch gesture {
        case .move: return .closedHand
        case .resize(let handle, _, _): return .resize(handle)
        case .draw: return .crosshair
        case .press, nil: break
        }
        switch mode {
        case .display:
            return hoveredDisplay == nil ? .arrow : .pointingHand
        case .window:
            return hoveredWindow == nil ? .arrow : .pointingHand
        case .region:
            guard let pointer, let region, region.isUsable else { return .crosshair }
            if let handle = Self.handle(at: pointer, of: region.rect) { return .resize(handle) }
            return region.rect.contains(pointer) ? .openHand : .crosshair
        }
    }

    /// The line under the buttons: what a click does here, and how to get out. In Window mode it
    /// says what sound the recording carries, because it is not what the Mac plays.
    public var helpText: String {
        switch mode {
        case .display: "Click a display to record it. Esc cancels."
        case .window: "Click a window to record it, with that app's sound. Esc cancels."
        case .region:
            region?.isUsable == true
                ? "Drag the handles or press the arrow keys to adjust, then Return. Esc cancels."
                : "Drag to choose an area to record. Esc cancels."
        }
    }

    /// The microphone switch's tooltip and what VoiceOver says. The state is said in words as well
    /// as shown in the symbol, and the key that presses it is named.
    public static func microphoneHelp(isOn: Bool) -> String {
        isOn ? "Microphone: on. Your voice is recorded. (M)" : "Microphone: off. Your voice is not recorded. (M)"
    }

    /// The sound switch's tooltip. A window recording carries only the audio of the application that
    /// owns the window, not everything the Mac plays (a ScreenCaptureKit rule), so in Window mode the
    /// switch is about that app's sound and says so; the other two modes carry the Mac's audio.
    public static func systemAudioHelp(isOn: Bool, mode: Mode) -> String {
        switch (mode, isOn) {
        case (.window, true): "App sound: on. Sound from this window's app is recorded. (S)"
        case (.window, false): "App sound: off. The recording has no sound from this window's app. (S)"
        case (_, true): "Mac audio: on. Sound from this Mac is recorded. (S)"
        case (_, false): "Mac audio: off. The recording has no sound from this Mac. (S)"
        }
    }
}

/// Where the control bar goes.
public enum CapturePickerLayout {
    /// The gap between the bar and whatever is under it: the Dock, or the edge of the display.
    public static let barMargin: CGFloat = 24

    /// The bar's frame in the display's own points: centred, `barMargin` above the Dock (the
    /// `bottomInset` of the display's visible area) and never off the display.
    public static func barFrame(size: CGSize, displaySize: CGSize, bottomInset: CGFloat) -> CGRect {
        let width = min(size.width, displaySize.width)
        let height = min(size.height, displaySize.height)
        let x = (displaySize.width - width) / 2
        let y = max(displaySize.height - bottomInset - barMargin - height, 0)
        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }
}
