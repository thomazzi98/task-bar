import CoreGraphics
import Foundation

/// A rectangle in whole pixels, with its origin at the top-left of an image.
public struct PixelRect: Equatable, Sendable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var isEmpty: Bool { width <= 0 || height <= 0 }

    /// This rectangle cut down to an image of the given size. Empty when nothing is left.
    public func clamped(toWidth imageWidth: Int, height imageHeight: Int) -> PixelRect {
        let left = max(x, 0)
        let top = max(y, 0)
        let right = min(x + width, imageWidth)
        let bottom = min(y + height, imageHeight)
        return PixelRect(x: left, y: top, width: max(right - left, 0), height: max(bottom - top, 0))
    }

    public func expanded(by margin: Int) -> PixelRect {
        PixelRect(x: x - margin, y: y - margin, width: width + 2 * margin, height: height + 2 * margin)
    }
}

/// An image as 8-bit pixels of four bytes each, row after row with no padding.
///
/// Only the first three bytes of a pixel are compared, so it does not matter whether the capture
/// is laid out as BGRA or RGBA, or whether the fourth byte is alpha or unused, as long as both
/// grids that are compared share the layout.
public struct PixelGrid: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]

    /// Nil unless `bytes` holds exactly `width * height` pixels.
    public init?(width: Int, height: Int, bytes: [UInt8]) {
        guard width > 0, height > 0, bytes.count == width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.bytes = bytes
    }
}

/// How much of a region of the screen is different between two captures of it.
public enum PixelComparison {
    /// A channel may differ by this much (out of 255) and still count as the same colour:
    /// compression and colour management are never exact.
    public static let defaultTolerance = 6

    /// The share of pixels inside `region` that differ between the two grids, 0...1. Nil when the
    /// grids are not the same size or the region holds no pixel.
    public static func changedFraction(
        between first: PixelGrid,
        and second: PixelGrid,
        inside region: PixelRect,
        tolerance: Int = defaultTolerance
    ) -> Double? {
        guard first.width == second.width, first.height == second.height else { return nil }
        let area = region.clamped(toWidth: first.width, height: first.height)
        guard !area.isEmpty else { return nil }

        var changed = 0
        first.bytes.withUnsafeBufferPointer { a in
            second.bytes.withUnsafeBufferPointer { b in
                for row in area.y..<(area.y + area.height) {
                    let start = (row * first.width + area.x) * 4
                    for column in 0..<area.width where differs(a, b, at: start + column * 4, tolerance: tolerance) {
                        changed += 1
                    }
                }
            }
        }
        return Double(changed) / Double(area.width * area.height)
    }

    /// The same for everything outside `region`, looking at every `step`th pixel in each
    /// direction: the rest of a display is large, and a sample says as much as all of it. This is
    /// the measure of how much the screen changes by itself between two captures.
    public static func changedFraction(
        between first: PixelGrid,
        and second: PixelGrid,
        outside region: PixelRect,
        tolerance: Int = defaultTolerance,
        step: Int = 4
    ) -> Double? {
        guard first.width == second.width, first.height == second.height else { return nil }
        let stride = max(step, 1)

        var sampled = 0
        var changed = 0
        first.bytes.withUnsafeBufferPointer { a in
            second.bytes.withUnsafeBufferPointer { b in
                for row in Swift.stride(from: 0, to: first.height, by: stride) {
                    let rowIsInside = row >= region.y && row < region.y + region.height
                    for column in Swift.stride(from: 0, to: first.width, by: stride) {
                        if rowIsInside, column >= region.x, column < region.x + region.width { continue }
                        sampled += 1
                        if differs(a, b, at: (row * first.width + column) * 4, tolerance: tolerance) { changed += 1 }
                    }
                }
            }
        }
        return sampled == 0 ? nil : Double(changed) / Double(sampled)
    }

    private static func differs(
        _ a: UnsafeBufferPointer<UInt8>,
        _ b: UnsafeBufferPointer<UInt8>,
        at offset: Int,
        tolerance: Int
    ) -> Bool {
        for channel in 0..<3 where abs(Int(a[offset + channel]) - Int(b[offset + channel])) > tolerance {
            return true
        }
        return false
    }
}

/// Where the panel is in a capture of its display.
public enum CaptureGeometry {
    /// The panel's rectangle in a capture of its display, with the origin at the top-left as a
    /// capture is laid out. Both frames are in AppKit screen coordinates (origin at the bottom
    /// left, y up); the capture's scale comes from its size against the display's.
    public static func pixelRect(
        windowFrame: CGRect,
        displayFrame: CGRect,
        imageWidth: Int,
        imageHeight: Int
    ) -> PixelRect {
        guard displayFrame.width > 0, displayFrame.height > 0 else { return PixelRect(x: 0, y: 0, width: 0, height: 0) }
        let scaleX = Double(imageWidth) / displayFrame.width
        let scaleY = Double(imageHeight) / displayFrame.height
        let left = (windowFrame.minX - displayFrame.minX) * scaleX
        let top = (displayFrame.maxY - windowFrame.maxY) * scaleY
        return PixelRect(
            x: Int(left.rounded()),
            y: Int(top.rounded()),
            width: Int((windowFrame.width * scaleX).rounded()),
            height: Int((windowFrame.height * scaleY).rounded())
        )
    }

    /// A rectangle of an image as fractions of its size (0...1, top-left origin), which is how a
    /// thumbnail of any size can be outlined.
    public static func unitRect(_ rect: PixelRect, imageWidth: Int, imageHeight: Int) -> CGRect {
        guard imageWidth > 0, imageHeight > 0 else { return .zero }
        return CGRect(
            x: Double(rect.x) / Double(imageWidth),
            y: Double(rect.y) / Double(imageHeight),
            width: Double(rect.width) / Double(imageWidth),
            height: Double(rect.height) / Double(imageHeight)
        )
    }
}

/// What the share check concludes from two captures of the panel's display, one taken with the
/// panel in it and one without.
///
/// The check reports what a capture made by this Mac, with the modern capture API, contains. It
/// never says anything about other tools: they may capture differently, which the wording says.
public enum ShareCheck {
    public enum Outcome: Equatable, Sendable {
        /// The panel's rectangle differs clearly between the two captures: it is in the first.
        case panelAppears
        /// It does not differ more than the rest of the screen does.
        case panelAbsent
        /// The screen changed too much by itself, or the difference is too small to call.
        case inconclusive
    }

    /// The two figures the verdict rests on, each a share of changed pixels, 0...1.
    public struct Measurement: Equatable, Sendable {
        /// Inside the panel's rectangle.
        public var panelChanged: Double
        /// Everywhere else, which is what changes when nothing was done to the screen.
        public var backgroundChanged: Double

        public init(panelChanged: Double, backgroundChanged: Double) {
            self.panelChanged = panelChanged
            self.backgroundChanged = backgroundChanged
        }
    }

    /// More than this much of the rest of the screen changing means a video or an animation was
    /// playing, and the two captures cannot be told apart reliably.
    static let noisyBackground = 0.20
    /// The panel region must change at least this much, and this much more than the background,
    /// to count as a panel in the capture.
    static let appearsAbove = 0.15
    static let appearsMargin = 0.10
    /// At or below this much more than the background, nothing was drawn there.
    static let absentWithin = 0.03

    public static func outcome(for measurement: Measurement) -> Outcome {
        if measurement.backgroundChanged > noisyBackground { return .inconclusive }
        let excess = measurement.panelChanged - measurement.backgroundChanged
        if measurement.panelChanged >= appearsAbove, excess >= appearsMargin { return .panelAppears }
        if excess <= absentWithin { return .panelAbsent }
        return .inconclusive
    }

    /// The one sentence shown under the thumbnail.
    public static func sentence(for outcome: Outcome, displayName: String) -> String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        switch outcome {
        case .panelAppears:
            return "If you share all of \(name.isEmpty ? "this display" : name), people see the panel (outlined). Sharing another display or a single window does not show it."
        case .panelAbsent:
            return "This capture did not include the panel. Other apps may capture differently; sharing a window or another display is the sure way."
        case .inconclusive:
            return "This check could not tell: the screen changed while it ran, or the panel looks too much like what is behind it. Try again."
        }
    }
}
