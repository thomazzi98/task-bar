import CoreGraphics
import Foundation

/// Where ScreenCaptureKit says the content sits in a picture, read from the picture's own attachments
/// (`SCStreamFrameInfo`). A window that is resized makes these change from one picture to the next,
/// which is how the recorder finds out without asking the window server any faster than it already does.
public struct RecordedFrameGeometry: Equatable, Sendable {
    /// Size and place of the content in the picture, in points of the picture.
    public var contentRect: CGRect
    /// How much the content was scaled to get into the picture.
    public var contentScale: Double
    /// Pixels per point of the display the content is on.
    public var scaleFactor: Double
    /// Where the content is on the screen, in points, when ScreenCaptureKit says.
    public var screenRect: CGRect?
    /// How many pictures in a row had this geometry, for telling how long the picture took to follow
    /// a window that was resized. Not part of what makes two geometries the same shape.
    public var pictures = 1

    public init(contentRect: CGRect, contentScale: Double, scaleFactor: Double, screenRect: CGRect? = nil) {
        self.contentRect = contentRect
        self.contentScale = contentScale
        self.scaleFactor = scaleFactor
        self.screenRect = screenRect
    }

    /// The same picture of the content, leaving out where the window is on the screen: a window that
    /// is dragged about changes that and nothing in the recording.
    public func hasSameShape(as other: RecordedFrameGeometry) -> Bool {
        contentRect == other.contentRect && contentScale == other.contentScale && scaleFactor == other.scaleFactor
            && screenRect?.size == other.screenRect?.size
    }
}
