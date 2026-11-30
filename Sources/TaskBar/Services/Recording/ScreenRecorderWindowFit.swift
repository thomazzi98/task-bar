import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import TaskBarCore

/// Keeps a recorded window in the middle of the picture when it is resized.
///
/// The file has one size, chosen at the start. ScreenCaptureKit scales a window that no longer matches
/// it to fit, but anchors it at the top-left and leaves the rest black. The pictures themselves say
/// when the window has a new size (`SCStreamFrameInfo.screenRect`), so nothing is polled: this is told
/// by the pipeline, works out where the window should go (`RecordingWindowFit`) and gives the stream a
/// configuration with that destination. A window that is being dragged by a corner changes size many
/// times a second, so it acts at most five times a second and always ends on the size the window has.
@available(macOS 15.0, *)
final class ScreenRecorderWindowFit: @unchecked Sendable {
    /// What a window recording needs to be fitted: the running stream, the configuration it began with,
    /// the picture's size and the window's size at the start.
    struct Setup {
        var stream: SCStream
        var configuration: SCStreamConfiguration
        var canvas: RecordingPixelSize
        var window: CGSize
    }

    /// The most often the stream's configuration is changed.
    private static let interval = Duration.milliseconds(200)

    private let lock = NSLock()
    private var setup: Setup?
    private var latest: CGSize?
    private var applied: CGSize?
    private var isWorking = false
    private var changes = 0
    private var failures = 0

    /// The window's size, as the latest picture says. Sizes that arrive before `begin` are remembered
    /// and acted on when it is called.
    func reported(_ size: CGSize) {
        lock.lock()
        latest = size
        lock.unlock()
        fitIfNeeded()
    }

    /// The stream is running: from here a new size is acted on.
    func begin(_ setup: Setup) {
        lock.lock()
        self.setup = setup
        lock.unlock()
        fitIfNeeded()
    }

    /// Stops acting, and says how many sizes the window had after the first and how many the picture
    /// could not follow.
    func end() -> (changes: Int, failures: Int) {
        lock.lock()
        defer { lock.unlock() }
        setup = nil
        return (changes, failures)
    }

    private func fitIfNeeded() {
        lock.lock()
        guard !isWorking, let setup, let latest, !RecordingWindowFit.isSameSize(latest, applied ?? setup.window) else {
            lock.unlock()
            return
        }
        isWorking = true
        lock.unlock()
        Task { [self] in await apply(setup, to: latest) }
    }

    private func apply(_ setup: Setup, to window: CGSize) async {
        let configuration = (setup.configuration.copy() as? SCStreamConfiguration) ?? setup.configuration
        // The whole canvas when the window is back to its starting shape.
        configuration.destinationRect = RecordingWindowFit.destination(canvas: setup.canvas, start: setup.window, window: window) ?? .zero
        var failed = false
        do {
            try await setup.stream.updateConfiguration(configuration)
        } catch {
            failed = true
            Log.recording.error("the window's new size could not be fitted: \(Log.describe(error), privacy: .public)")
        }
        lock.withLock {
            // A stream that was stopped meanwhile refuses the change, which is not the picture failing to follow.
            if self.setup != nil {
                applied = window
                changes += 1
                if failed { failures += 1 }
            }
        }
        try? await Task.sleep(for: Self.interval)
        lock.withLock { isWorking = false }
        fitIfNeeded()
    }
}
