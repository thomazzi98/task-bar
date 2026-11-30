import CoreGraphics
import Foundation

/// The size, in pixels, of the pictures a screen recording is made of.
public struct RecordingPixelSize: Equatable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var pixelCount: Int { width * height }
}

/// How many pixels a recording of a stretch of screen has.
///
/// H.264 and HEVC both work in blocks of pairs of pixels, so the sides are even. A 5K display
/// would otherwise ask the hardware encoder for more than it takes, so the long edge is capped and
/// the shape kept.
public enum RecordingPixelRule {
    /// Four thousand and some is where hardware encoders stop and players start to stutter.
    public static let maximumLongEdge = 3840
    /// A region a few points wide still has to be a picture a player can open.
    public static let minimumShortEdge = 16

    /// `points` is the stretch of screen in points and `scale` the pixels per point of the display
    /// it is on. `sharp` keeps the display's own pixels, so small text stays crisp, up to the cap on
    /// the long edge; `compact` takes one pixel per point, a quarter of the pixels on a Retina display.
    public static func size(points: CGSize, scale: Double, detail: ScreenRecordingOptions.Detail) -> RecordingPixelSize {
        // A scale below 1 never happens on a Mac; guarding it keeps a bad value from shrinking the picture.
        let factor = detail == .sharp ? max(scale, 1) : 1
        var width = Double(points.width) * factor
        var height = Double(points.height) * factor
        guard width.isFinite, height.isFinite, width > 0, height > 0 else {
            return RecordingPixelSize(width: minimumShortEdge, height: minimumShortEdge)
        }

        // A region too thin to be a picture grows, in both directions so its shape survives.
        let shortEdge = min(width, height)
        if shortEdge < Double(minimumShortEdge) {
            let growth = Double(minimumShortEdge) / shortEdge
            width *= growth
            height *= growth
        }
        let longEdge = max(width, height)
        if longEdge > Double(maximumLongEdge) {
            let shrink = Double(maximumLongEdge) / longEdge
            width *= shrink
            height *= shrink
        }
        return RecordingPixelSize(width: evenFloor(width), height: evenFloor(height))
    }

    /// Down to the even number, never below 2. Down, so a picture is never asked for more than
    /// the screen has. The sliver added first is for a product that should be a whole number and
    /// came out a hair under it.
    private static func evenFloor(_ value: Double) -> Int {
        max(Int((value + 1e-6).rounded(.down)) & ~1, 2)
    }
}

/// The bitrate a recording's video is encoded at.
///
/// Screen content is mostly still with bursts of change, so a budget in bits per pixel per frame
/// is only what the encoder may spend on the busy moments: measured on this Mac's own display it
/// used about a quarter of it on an ordinary screen and about a third with something moving, and it
/// went over it on motion with no pattern in it, which is why the writer also sets a ceiling over
/// any one second. The constants come from those measurements, not from a rule of thumb for camera
/// video.
public enum RecordingBitrateRule {
    /// Bits per pixel per frame by codec. HEVC gets the same picture across in about two thirds.
    public static func bitsPerPixelPerFrame(for codec: ScreenRecordingOptions.Codec) -> Double {
        switch codec {
        case .h264: 0.03
        case .hevc: 0.02
        }
    }

    /// A floor so a small window still has a picture and a ceiling so a huge one does not write
    /// gigabytes an hour.
    public static let minimumBitsPerSecond = 600_000
    public static let maximumBitsPerSecond = 12_000_000

    public static func bitsPerSecond(
        size: RecordingPixelSize, framesPerSecond: Int, codec: ScreenRecordingOptions.Codec
    ) -> Int {
        let frames = Double(max(framesPerSecond, 1))
        let wanted = Double(size.pixelCount) * frames * bitsPerPixelPerFrame(for: codec)
        return min(max(Int(wanted.rounded()), minimumBitsPerSecond), maximumBitsPerSecond)
    }
}
