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

    /// How much more each picture is given when there are few of them: 1.3 at 15 frames per second,
    /// falling to 1 at 30 and above. Halving the frame rate halves the work and about the bytes of
    /// moving content, but each picture of a slide or a page of code then has to carry more of the
    /// screen by itself, and small text is what goes soft first. So the budget falls to 65% and not
    /// to 50%.
    public static func perFrameFactor(framesPerSecond: Int) -> Double {
        let reduction = min(max(Double(30 - framesPerSecond) / 15, 0), 1)
        return 1 + 0.3 * reduction
    }

    /// A floor so a small window still has a picture and a ceiling so a huge one does not write
    /// gigabytes an hour.
    public static let minimumBitsPerSecond = 600_000
    public static let maximumBitsPerSecond = 12_000_000

    public static func bitsPerSecond(
        size: RecordingPixelSize, framesPerSecond: Int, codec: ScreenRecordingOptions.Codec
    ) -> Int {
        let frames = Double(max(framesPerSecond, 1))
        let perFrame = bitsPerPixelPerFrame(for: codec) * perFrameFactor(framesPerSecond: framesPerSecond)
        let wanted = Double(size.pixelCount) * frames * perFrame
        return min(max(Int(wanted.rounded()), minimumBitsPerSecond), maximumBitsPerSecond)
    }
}

/// How often the video has a picture a viewer can jump to.
///
/// A keyframe costs more on a screen full of text than all the pictures between two of them, so on a
/// screen that hardly changes the interval is the biggest lever on the size: measured offline on a
/// page of code with a clock and a blinking cursor, 3.38 MB per minute at a keyframe every 10 s and
/// 1.21 at every 30 s; typing, 3.66 and 1.46. Continuous motion needs the opposite, so the interval
/// is also capped in frames, and the encoder honours whichever comes first: with motion a keyframe
/// still comes every ten seconds' worth of frames and the size does not move.
public enum RecordingKeyframeRule {
    /// The longest between two keyframes of a screen that does not move.
    public static let maximumSeconds: Double = 30
    /// The cap in frames, as seconds of frames at the recording's rate.
    public static let frameCapSeconds: Double = 10

    public static func maximumFrames(framesPerSecond: Int) -> Int {
        max(Int((Double(max(framesPerSecond, 1)) * frameCapSeconds).rounded()), 1)
    }
}
