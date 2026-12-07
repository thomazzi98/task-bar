import CoreGraphics
import Foundation

// The vocabulary the screen recorder and its picker share.
//
// Every frame in this folder is in the **capture coordinate space**, the one ScreenCaptureKit and
// the Quartz window list report: the origin is the top-left corner of the primary display, y grows
// downwards, and the unit is the point. AppKit's screen coordinates (origin at the bottom-left,
// y upwards) are converted at the edge, by the code that talks to `NSScreen` and `NSWindow`.

/// A display that can be recorded.
public struct CaptureDisplay: Equatable, Sendable, Identifiable {
    /// The `CGDirectDisplayID`.
    public var id: UInt32
    /// What the person calls it, such as "Built-in Display".
    public var name: String
    public var frame: CGRect
    /// Pixels per point: 2 on a Retina display.
    public var scale: Double

    public init(id: UInt32, name: String, frame: CGRect, scale: Double) {
        self.id = id
        self.name = name
        self.frame = frame
        self.scale = scale
    }
}

/// A window that can be recorded: an ordinary window of another application.
public struct CaptureWindow: Equatable, Sendable, Identifiable {
    /// The `CGWindowID`, which is also `SCWindow.windowID`.
    public var id: UInt32
    public var frame: CGRect
    public var appName: String
    /// Empty when the window has no title.
    public var title: String

    public init(id: UInt32, frame: CGRect, appName: String, title: String = "") {
        self.id = id
        self.frame = frame
        self.appName = appName
        self.title = title
    }
}

/// What is on screen when the picker opens.
public struct CaptureCandidates: Equatable, Sendable {
    public var displays: [CaptureDisplay]
    /// Front to back, so the first window that contains a point is the one the person sees there.
    public var windows: [CaptureWindow]

    public init(displays: [CaptureDisplay], windows: [CaptureWindow] = []) {
        self.displays = displays
        self.windows = windows
    }
}

/// What a screen recording captures.
public enum CaptureTarget: Equatable, Sendable, Codable {
    /// A whole display.
    case display(id: UInt32)
    /// One window, followed wherever it moves, and whole even where other windows cover it.
    case window(id: UInt32)
    /// A rectangle of one display. `rect` is in that display's own points: its origin is the
    /// display's top-left corner.
    case region(displayID: UInt32, rect: CGRect)
}

/// The choices a screen recording is made with.
public struct ScreenRecordingOptions: Equatable, Sendable {
    public enum Codec: String, Sendable, CaseIterable {
        /// Plays everywhere.
        case h264
        /// About two thirds of the size, for players that have it.
        case hevc
    }

    public enum Detail: String, Sendable, CaseIterable {
        /// Every pixel of the display, so small text stays crisp.
        case sharp
        /// One pixel per point: a quarter of the pixels on a Retina display.
        case compact
    }

    /// What the Mac plays.
    public var capturesSystemAudio: Bool
    public var capturesMicrophone: Bool
    public var framesPerSecond: Int
    public var codec: Codec
    public var detail: Detail
    public var showsCursor: Bool
    /// TaskBar's own windows (the popover, the meeting panel) are left out of a display or region
    /// recording unless this is set.
    public var includesOwnWindows: Bool

    public init(
        capturesSystemAudio: Bool = true,
        capturesMicrophone: Bool = true,
        framesPerSecond: Int = 30,
        codec: Codec = .h264,
        detail: Detail = .sharp,
        showsCursor: Bool = true,
        includesOwnWindows: Bool = false
    ) {
        self.capturesSystemAudio = capturesSystemAudio
        self.capturesMicrophone = capturesMicrophone
        self.framesPerSecond = framesPerSecond
        self.codec = codec
        self.detail = detail
        self.showsCursor = showsCursor
        self.includesOwnWindows = includesOwnWindows
    }
}

/// What the picker hands back when the person chooses.
public struct CaptureChoice: Equatable, Sendable {
    public var target: CaptureTarget
    /// What the person would call it, for the file name and the interface: the display's name, the
    /// window's application, or "Region".
    public var name: String
    public var capturesSystemAudio: Bool
    public var capturesMicrophone: Bool

    public init(target: CaptureTarget, name: String, capturesSystemAudio: Bool, capturesMicrophone: Bool) {
        self.target = target
        self.name = name
        self.capturesSystemAudio = capturesSystemAudio
        self.capturesMicrophone = capturesMicrophone
    }
}
