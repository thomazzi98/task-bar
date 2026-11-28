import AppKit
import CoreGraphics
import Observation
@preconcurrency import ScreenCaptureKit
import TaskBarCore

/// What the panel says about screen sharing, and the one way to test it: a capture of the panel's
/// display with the panel in it and another without, compared.
///
/// The panel is an ordinary window. Whether a share shows it depends on what is shared (a window,
/// a display, a browser tab) and on the app doing the capturing, so the interface never promises
/// anything about it. The facts needing no permission feed the exposure chip; the check, which
/// needs Screen Recording, says what a capture made on this Mac with the system's own capture
/// API contains, and nothing more.
@MainActor
@Observable
final class ScreenShareGuard {
    /// What a finished check found, with what the card needs to draw it.
    struct Report {
        var outcome: ShareCheck.Outcome
        var displayName: String
        /// The capture that included the panel, small.
        var thumbnail: NSImage
        /// The panel in the thumbnail, as fractions of its size with the origin at the top-left.
        var outline: CGRect
        var measurement: ShareCheck.Measurement
        /// ScreenCaptureKit listed the panel as a window. When it did not, there was nothing for
        /// the first capture to include.
        var panelWasListed: Bool

        var sentence: String { ShareCheck.sentence(for: outcome, displayName: displayName) }
    }

    enum State {
        case idle
        case running
        case failed(message: String, offersPrivacySettings: Bool)
        case finished(Report)
    }

    private(set) var state = State.idle

    /// The panel's window, set by the controller that owns it.
    @ObservationIgnored var windowProvider: () -> NSWindow? = { nil }
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var checkedFrame: CGRect?

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    /// Runs the share check on the panel's display. Needs Screen Recording; without it the state
    /// says so and the first press shows the system prompt.
    func runCheck() {
        guard !isRunning, let window = windowProvider() else { return }
        state = .running
        checkedFrame = window.frame
        task = Task { [weak self] in
            do {
                let measured = try await Self.measure(window: window)
                self?.state = .finished(measured.report)
            } catch {
                let failure = ScreenCaptureFailure.from(error)
                self?.state = .failed(message: failure.localizedDescription, offersPrivacySettings: failure.offersPrivacySettings)
            }
        }
    }

    /// A result describes the panel where it was. Once it moves or changes size, the result no
    /// longer applies and is dropped.
    func panelFrameDidChange(_ frame: CGRect) {
        guard !isRunning, let checkedFrame, checkedFrame != frame else { return }
        self.checkedFrame = nil
        state = .idle
    }

    func reset() {
        guard !isRunning else { return }
        state = .idle
        checkedFrame = nil
    }

    /// Shows a made-up state, without capturing anything. Used only by the snapshot renderer.
    func applyPreview(_ state: State) {
        self.state = state
    }

    // MARK: Display facts

    /// What the exposure chip is worked out from, with no permission needed.
    struct Facts: Equatable {
        var exposure: ShareExposure
        var displayName: String
        var canMoveToOtherDisplay: Bool
    }

    static func facts(panelFrame: CGRect) -> Facts {
        let displays = DisplayProbe.displays()
        let current = PanelPlacement.display(containing: panelFrame, in: displays)
            ?? PanelPlacement.defaultDisplay(in: displays)
        let name = current?.name ?? "Display"
        return Facts(
            exposure: ShareExposure(displayCount: displays.count, isMirrored: DisplayProbe.isMirrored(), displayName: name),
            displayName: name,
            canMoveToOtherDisplay: displays.count > 1
        )
    }

    // MARK: The check

    /// The two captures and what was measured on them.
    struct Measured {
        var report: Report
        var displayID: UInt32
        var pixelWidth: Int
        var pixelHeight: Int
        var panelRect: PixelRect
        var captureSeconds: TimeInterval
    }

    /// How far around the panel is left out of the "rest of the screen", so that whatever the
    /// window draws just beyond its edge cannot be counted as the screen changing by itself.
    private static let guardBand = 32
    private static let maximumLongEdge = 2560
    private static let thumbnailWidth = 360

    /// Captures `window`'s display twice, once with the window and once without it, and compares
    /// the window's rectangle between them. TaskBar's other windows are left out of both captures,
    /// so only the panel differs.
    static func measure(window: NSWindow) async throws -> Measured {
        try ScreenCapturer.requestAccessIfNeeded()
        guard let screen = screen(holding: window.frame), let displayID = DisplayProbe.displayID(of: screen) else {
            throw ScreenCaptureFailure.nothingToCapture
        }
        let content = try await ScreenCapturer.shareableContent()
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureFailure.nothingToCapture
        }

        let excluded = ScreenCapturer.ownApplication(in: content).map { [$0] } ?? []
        // The window number is the window id ScreenCaptureKit lists. Not listed means nothing to
        // include, which the report says.
        let listed = content.windows.first { $0.windowID == CGWindowID(window.windowNumber) }
        let withPanel = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: listed.map { [$0] } ?? [])
        let withoutPanel = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])

        let size = ImageSizing.fit(
            width: Int(display.frame.width), height: Int(display.frame.height), maximumLongEdge: maximumLongEdge
        )
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.showsCursor = false
        configuration.ignoreShadowsDisplay = true
        configuration.colorSpaceName = CGColorSpace.sRGB

        let started = ContinuousClock.now
        let first = try await ScreenCapturer.capture(withPanel, configuration)
        let second = try await ScreenCapturer.capture(withoutPanel, configuration)
        let elapsed = ContinuousClock.now - started

        guard let firstGrid = ImageBuffers.pixelGrid(of: first), let secondGrid = ImageBuffers.pixelGrid(of: second),
              firstGrid.width == secondGrid.width, firstGrid.height == secondGrid.height
        else { throw ScreenCaptureFailure.failed("The two captures could not be compared.") }

        let rect = CaptureGeometry.pixelRect(
            windowFrame: window.frame, displayFrame: screen.frame, imageWidth: firstGrid.width, imageHeight: firstGrid.height
        )
        guard let panelChanged = PixelComparison.changedFraction(between: firstGrid, and: secondGrid, inside: rect),
              let backgroundChanged = PixelComparison.changedFraction(
                between: firstGrid, and: secondGrid, outside: rect.expanded(by: guardBand)
              )
        else { throw ScreenCaptureFailure.failed("The panel is not on the captured display.") }

        let measurement = ShareCheck.Measurement(panelChanged: panelChanged, backgroundChanged: backgroundChanged)
        let report = Report(
            outcome: ShareCheck.outcome(for: measurement),
            displayName: screen.localizedName,
            thumbnail: thumbnail(of: first),
            outline: CaptureGeometry.unitRect(rect, imageWidth: firstGrid.width, imageHeight: firstGrid.height),
            measurement: measurement,
            panelWasListed: listed != nil
        )
        return Measured(
            report: report,
            displayID: displayID,
            pixelWidth: firstGrid.width,
            pixelHeight: firstGrid.height,
            panelRect: rect,
            captureSeconds: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        )
    }

    private static func thumbnail(of image: CGImage) -> NSImage {
        let width = thumbnailWidth
        let height = max(image.height * width / max(image.width, 1), 1)
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
           ) {
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            if let scaled = context.makeImage() { return NSImage(cgImage: scaled, size: NSSize(width: width, height: height)) }
        }
        return NSImage(cgImage: image, size: NSSize(width: width, height: height))
    }

    /// The screen that holds most of `frame`.
    static func screen(holding frame: CGRect) -> NSScreen? {
        NSScreen.screens.max { lhs, rhs in
            area(lhs.frame.intersection(frame)) < area(rhs.frame.intersection(frame))
        }.flatMap { area($0.frame.intersection(frame)) > 0 ? $0 : nil }
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }
}
