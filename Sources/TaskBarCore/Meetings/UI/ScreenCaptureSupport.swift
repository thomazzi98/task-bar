import CoreGraphics
import Foundation

/// How a screenshot is made small enough to send to the assistant.
public enum ImageSizing {
    /// The size an image of `width` x `height` pixels is captured at: the same shape, with its
    /// longer side no more than `maximumLongEdge`. Never larger than the original, because a
    /// screenshot scaled up carries no more to read and costs more to send.
    public static func fit(width: Int, height: Int, maximumLongEdge: Int) -> (width: Int, height: Int) {
        let longEdge = max(width, height)
        guard width > 0, height > 0, maximumLongEdge > 0, longEdge > maximumLongEdge else {
            return (max(width, 1), max(height, 1))
        }
        let scale = Double(maximumLongEdge) / Double(longEdge)
        return (max(Int((Double(width) * scale).rounded()), 1), max(Int((Double(height) * scale).rounded()), 1))
    }
}

/// The limits on a screenshot sent to the assistant, and how to meet them.
public enum JPEGBudget {
    /// The longer side, in pixels. Larger images are scaled down by the model anyway.
    public static let maximumLongEdge = 1568
    /// A little under a megabyte, so one screenshot never dominates a request.
    public static let maximumBytes = 950_000
    /// Tried in order, best first.
    public static let qualities: [Double] = [0.85, 0.75, 0.65, 0.55, 0.45, 0.35]

    /// Encodes with the best quality that fits in `maximumBytes`. When even the lowest does not
    /// fit, the smallest result is returned anyway: a large screenshot is better than none.
    public static func smallestFitting(
        maximumBytes: Int = JPEGBudget.maximumBytes,
        qualities: [Double] = JPEGBudget.qualities,
        encode: (Double) -> Data?
    ) -> (data: Data, quality: Double)? {
        var smallest: (data: Data, quality: Double)?
        for quality in qualities {
            guard let data = encode(quality) else { continue }
            if data.count <= maximumBytes { return (data, quality) }
            if smallest.map({ data.count < $0.data.count }) ?? true { smallest = (data, quality) }
        }
        return smallest
    }
}

/// A display as screen capture sees it: its identifier and its frame in the global coordinate
/// space, whose origin is the top-left of the main display.
public struct DisplayRegion: Equatable, Sendable {
    public var id: UInt32
    public var frame: CGRect

    public init(id: UInt32, frame: CGRect) {
        self.id = id
        self.frame = frame
    }
}

/// Which display a screenshot is taken of.
public enum DisplayChoice {
    public enum Reason: String, Equatable, Sendable {
        /// The display that holds the window the user is working in.
        case frontmostWindow
        case pointer
        case mainDisplay
    }

    /// The display holding the frontmost window, else the one under the pointer, else the main
    /// display. `windowFrames` are the candidate windows, the most recently used first; a window
    /// that spans two displays belongs to the one it covers more.
    public static func choose(
        windowFrames: [CGRect],
        pointer: CGPoint?,
        displays: [DisplayRegion],
        mainDisplayID: UInt32
    ) -> (id: UInt32, reason: Reason)? {
        guard !displays.isEmpty else { return nil }

        for frame in windowFrames {
            let best = displays
                .map { (display: $0, area: overlap($0.frame, frame)) }
                .filter { $0.area > 0 }
                .max { $0.area < $1.area }
            if let best { return (best.display.id, .frontmostWindow) }
        }
        if let pointer, let display = displays.first(where: { $0.frame.contains(pointer) }) {
            return (display.id, .pointer)
        }
        let main = displays.first { $0.id == mainDisplayID } ?? displays[0]
        return (main.id, .mainDisplay)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let shared = a.intersection(b)
        return shared.isNull ? 0 : shared.width * shared.height
    }
}
