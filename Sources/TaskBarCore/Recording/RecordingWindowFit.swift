import CoreGraphics
import Foundation

/// Where a window goes in the picture of a recording when the window is resized after the recording
/// began.
///
/// A video track has one size, the one chosen at the start, so a window that grows or shrinks has to
/// be fitted into that canvas. Left alone, ScreenCaptureKit scales it to fit but puts it in the
/// top-left corner, so the picture slides to one side and the rest is black. This puts it in the
/// middle: all of the window stays in the picture, with its own shape, at the density the recording
/// began with when it fits and scaled down only as far as it must when it does not. It is never scaled
/// up past that density, because stretching a shrunken window to fill the frame only makes it soft.
public enum RecordingWindowFit {
    /// The part of the canvas (in its pixels, origin at the top-left) the window is drawn in, or nil
    /// when it fills the canvas to within a pixel or two, which is what a window that is back at its
    /// starting shape does.
    ///
    /// `start` is the size in points the window had when the recording began and `window` the size it
    /// has now. The canvas is `canvas` pixels and does not change.
    public static func destination(canvas: RecordingPixelSize, start: CGSize, window: CGSize) -> CGRect? {
        guard canvas.width > 0, canvas.height > 0, start.width > 0, start.height > 0, window.width > 0, window.height > 0,
              start.width.isFinite, start.height.isFinite, window.width.isFinite, window.height.isFinite
        else { return nil }
        let width = Double(canvas.width)
        let height = Double(canvas.height)
        // Pixels per point the recording began with: the density to keep while the window fits.
        let density = min(width / Double(start.width), height / Double(start.height))
        let scale = min(density, width / Double(window.width), height / Double(window.height))
        let fittedWidth = min(even(Double(window.width) * scale), canvas.width)
        let fittedHeight = min(even(Double(window.height) * scale), canvas.height)
        if fittedWidth >= canvas.width - 2, fittedHeight >= canvas.height - 2 { return nil }
        // An even offset keeps the chroma of 4:2:0 video on whole pixels of the picture.
        let x = (canvas.width - fittedWidth) / 2 / 2 * 2
        let y = (canvas.height - fittedHeight) / 2 / 2 * 2
        return CGRect(x: x, y: y, width: fittedWidth, height: fittedHeight)
    }

    /// Whether two window sizes are the same one: sizes are fractions of a point apart without anyone
    /// having resized anything.
    public static func isSameSize(_ first: CGSize, _ second: CGSize) -> Bool {
        abs(first.width - second.width) < 0.5 && abs(first.height - second.height) < 0.5
    }

    private static func even(_ value: Double) -> Int {
        max(2, Int((value / 2).rounded()) * 2)
    }
}
