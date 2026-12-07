import AppKit
import CoreGraphics
import ImageIO
@preconcurrency import ScreenCaptureKit
import TaskBarCore
import UniformTypeIdentifiers

/// Panes of System Settings > Privacy & Security that meetings send the user to.
enum PrivacyPane {
    static let microphone = "com.apple.preference.security?Privacy_Microphone"
    static let screenRecording = "com.apple.preference.security?Privacy_ScreenCapture"
    /// The anchor of "Allow applications to record your system audio", read from System Settings'
    /// own search index on macOS 26. On the Screen & System Audio Recording page.
    static let systemAudio = "com.apple.preference.security?Privacy_AudioCapture"
}

/// Why the screen could not be captured, in words for the card the person reads.
enum ScreenCaptureFailure: LocalizedError, Equatable {
    case notPermitted
    case nothingToCapture
    case failed(String)

    /// Matched by the answer card to offer `Open Privacy Settings` next to it.
    /// Said in the middle of a call too, so it never suggests quitting: that would stop the recording.
    static let notPermittedMessage = "Screen Recording is off for TaskBar. After the meeting, turn it on in System Settings and reopen TaskBar."

    var errorDescription: String? {
        switch self {
        case .notPermitted: Self.notPermittedMessage
        case .nothingToCapture: "There is no screen to capture."
        case .failed(let reason): "The screen could not be captured: \(reason)"
        }
    }

    /// The fix is in System Settings > Privacy & Security.
    var offersPrivacySettings: Bool { self == .notPermitted }

    /// ScreenCaptureKit reports a missing permission as an error of its own domain.
    static func from(_ error: Error) -> ScreenCaptureFailure {
        if let failure = error as? ScreenCaptureFailure { return failure }
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain, nsError.code == -3801 { return .notPermitted }
        return .failed(error.localizedDescription)
    }
}

/// A screenshot ready to send, and how it was made.
struct CapturedScreen {
    var jpeg: Data
    var pixelWidth: Int
    var pixelHeight: Int
    var quality: Double
    var displayName: String
    var displayID: UInt32
    var reason: DisplayChoice.Reason
}

/// Takes the screenshots the assistant looks at: the display holding the window the user is
/// working in, without TaskBar's own windows, scaled and compressed to what a request should carry.
///
/// The permission is Screen Recording. It cannot be switched on from inside the app: the first
/// request makes macOS show its prompt, and after it is allowed macOS wants the app reopened.
@MainActor
enum ScreenCapturer {
    private static var hasRequestedAccess = false

    static var isPermitted: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks macOS for Screen Recording the first time it is needed, which shows the system prompt.
    /// Never asked twice in a run: afterwards the person is pointed at System Settings instead.
    static func requestAccessIfNeeded() throws {
        if CGPreflightScreenCaptureAccess() { return }
        if !hasRequestedAccess {
            hasRequestedAccess = true
            _ = CGRequestScreenCaptureAccess()
        }
        throw ScreenCaptureFailure.notPermitted
    }

    /// The screenshot for the assistant. The Screen key is pressed during a call, where the system's
    /// permission prompt would land on top of it, so without the permission this only says so.
    /// `prompting` is for the developer commands, which are run to be prompted.
    static func captureForAssistant(prompting: Bool = false) async throws -> CapturedScreen {
        if prompting {
            try requestAccessIfNeeded()
        } else if !CGPreflightScreenCaptureAccess() {
            throw ScreenCaptureFailure.notPermitted
        }
        let content = try await shareableContent()
        let (display, reason) = try chooseDisplay(in: content)

        // Excluding the application leaves out the popover and the meeting panel together, and
        // anything else TaskBar shows.
        let own = ownApplication(in: content)
        let filter = SCContentFilter(display: display, excludingApplications: own.map { [$0] } ?? [], exceptingWindows: [])

        let size = ImageSizing.fit(
            width: Int(display.frame.width), height: Int(display.frame.height), maximumLongEdge: JPEGBudget.maximumLongEdge
        )
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.showsCursor = false
        configuration.colorSpaceName = CGColorSpace.sRGB

        let image = try await capture(filter, configuration)
        guard let opaque = ImageBuffers.opaqueCopy(of: image),
              let encoded = JPEGBudget.smallestFitting(encode: { ImageBuffers.jpeg(of: opaque, quality: $0) })
        else { throw ScreenCaptureFailure.failed("The image could not be encoded.") }

        return CapturedScreen(
            jpeg: encoded.data,
            pixelWidth: opaque.width,
            pixelHeight: opaque.height,
            quality: encoded.quality,
            displayName: name(ofDisplay: display.displayID),
            displayID: display.displayID,
            reason: reason
        )
    }

    // MARK: ScreenCaptureKit

    static func shareableContent() async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenCaptureFailure.from(error)
        }
    }

    static func capture(_ filter: SCContentFilter, _ configuration: SCStreamConfiguration) async throws -> CGImage {
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            throw ScreenCaptureFailure.from(error)
        }
    }

    /// TaskBar's own entry among the running applications, found by process id: a build run
    /// outside an app bundle has no bundle identifier to look for.
    static func ownApplication(in content: SCShareableContent) -> SCRunningApplication? {
        content.applications.first { $0.processID == getpid() }
    }

    // MARK: Choosing the display

    /// The display with the frontmost window, else the one under the pointer, else the main one.
    private static func chooseDisplay(in content: SCShareableContent) throws -> (SCDisplay, DisplayChoice.Reason) {
        let regions = content.displays.map { DisplayRegion(id: $0.displayID, frame: $0.frame) }
        let choice = DisplayChoice.choose(
            windowFrames: frontmostWindowFrames(in: content),
            // Quartz coordinates, like the frames ScreenCaptureKit reports.
            pointer: CGEvent(source: nil)?.location,
            displays: regions,
            mainDisplayID: CGMainDisplayID()
        )
        guard let choice, let display = content.displays.first(where: { $0.displayID == choice.id }) else {
            throw ScreenCaptureFailure.nothingToCapture
        }
        return (display, choice.reason)
    }

    /// The windows of the application the user is working in, the active one first. TaskBar
    /// itself is skipped: it never takes the focus a person works in.
    private static func frontmostWindowFrames(in content: SCShareableContent) -> [CGRect] {
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let own = getpid()
        let candidates = content.windows.filter { window in
            window.windowLayer == 0 && window.isOnScreen
                && window.frame.width > 40 && window.frame.height > 40
                && window.owningApplication?.processID != own
        }
        let ofFrontmost = candidates.filter { $0.owningApplication?.processID == frontmost }
        let ordered = ofFrontmost.isEmpty ? candidates : ofFrontmost
        return ordered.sorted { $0.isActive && !$1.isActive }.map(\.frame)
    }

    /// What the person calls the display, such as "Built-in Display".
    static func name(ofDisplay id: CGDirectDisplayID) -> String {
        NSScreen.screens.first { DisplayProbe.displayID(of: $0) == id }?.localizedName ?? "Display \(id)"
    }
}

/// Pixel work on captured images.
enum ImageBuffers {
    /// The image drawn into an opaque sRGB bitmap: JPEG has no alpha, and every comparison needs
    /// the same layout.
    static func bitmap(of image: CGImage) -> CGContext? {
        guard image.width > 0, image.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context
    }

    static func opaqueCopy(of image: CGImage) -> CGImage? {
        bitmap(of: image)?.makeImage()
    }

    /// The pixels of an image as the comparison reads them: four bytes each, no row padding.
    static func pixelGrid(of image: CGImage) -> PixelGrid? {
        guard let context = bitmap(of: image), let base = context.data else { return nil }
        let width = context.width
        let height = context.height
        let rowBytes = width * 4
        var bytes = [UInt8](repeating: 0, count: rowBytes * height)
        let source = base.assumingMemoryBound(to: UInt8.self)
        for row in 0..<height {
            bytes.withUnsafeMutableBufferPointer { buffer in
                guard let destination = buffer.baseAddress else { return }
                (destination + row * rowBytes).update(from: source + row * context.bytesPerRow, count: rowBytes)
            }
        }
        return PixelGrid(width: width, height: height, bytes: bytes)
    }

    static func jpeg(of image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// A small copy for the interface, from the file or the bytes, decoded without reading the
    /// whole picture.
    static func thumbnail(from source: CGImageSource, maximumPixelSize: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ] as CFDictionary)
    }
}
