import CoreGraphics
import Foundation

/// Conversions between AppKit's screen coordinates and the capture coordinate space.
///
/// AppKit puts the origin at the bottom-left of the primary display and grows y upwards; the capture
/// space (see `CaptureTarget.swift`) puts it at the top-left of the same display and grows y downwards.
/// The primary display therefore decides the flip for every display, whatever its own height, and a
/// display placed above or to the left of it has negative coordinates in the capture space.
public enum ScreenCoordinates {
    /// The height of the primary display, which is what flips y between the two spaces: the frame
    /// whose origin is the AppKit origin. `NSScreen.screens` lists it first, which is the fallback
    /// for a set of frames in which none sits at the origin.
    public static func primaryHeight(ofAppKitFrames frames: [CGRect]) -> CGFloat? {
        (frames.first { $0.origin == .zero } ?? frames.first)?.height
    }

    public static func capture(fromAppKit point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    public static func appKit(fromCapture point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    public static func capture(fromAppKit rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    public static func appKit(fromCapture rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// `rect`, a rectangle in the capture space, as the display's own points: its origin is the
    /// display's top-left corner. This is how `CaptureTarget.region` is stated.
    public static func local(_ rect: CGRect, in displayFrame: CGRect) -> CGRect {
        rect.offsetBy(dx: -displayFrame.minX, dy: -displayFrame.minY)
    }

    /// The inverse of `local(_:in:)`.
    public static func global(_ rect: CGRect, in displayFrame: CGRect) -> CGRect {
        rect.offsetBy(dx: displayFrame.minX, dy: displayFrame.minY)
    }

    public static func local(_ point: CGPoint, in displayFrame: CGRect) -> CGPoint {
        CGPoint(x: point.x - displayFrame.minX, y: point.y - displayFrame.minY)
    }

    public static func global(_ point: CGPoint, in displayFrame: CGRect) -> CGPoint {
        CGPoint(x: point.x + displayFrame.minX, y: point.y + displayFrame.minY)
    }

    /// The display that holds `point`; failing that the nearest one, because the pointer can rest on
    /// the far edge of a display, which `CGRect.contains` leaves out. Nil only without displays.
    public static func display(at point: CGPoint, in displays: [CaptureDisplay]) -> CaptureDisplay? {
        if let holder = displays.first(where: { $0.frame.contains(point) }) { return holder }
        return displays.min { distance(from: point, to: $0.frame) < distance(from: point, to: $1.frame) }
    }

    /// How far `point` is from `rect`: zero inside it.
    static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}
