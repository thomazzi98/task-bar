import AppKit
import TaskBarCore

/// What a screen recording does when the Mac sleeps and when the app quits.
///
/// Sleep stops the recording and saves it: a recording nobody is watching, over a closed lid, is
/// not one anybody asked for, and nothing restarts on wake. Quitting asks nothing: it finishes the
/// file first, for a bounded time. Everything else is `ScreenRecordingViewModel`'s.
@MainActor
final class ScreenRecordingLifecycle {
    private weak var model: ScreenRecordingViewModel?
    private var observers: [NSObjectProtocol] = []
    /// The system is shutting down or logging out. Waiting would hold the shutdown up, and the
    /// partial file is finished at the next launch.
    private var isSystemQuitting = false

    /// Starts watching. The observers live as long as the app does, so they are never removed.
    func start(model: ScreenRecordingViewModel) {
        self.model = model
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.willSleep() }
            },
            center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isSystemQuitting = true }
            }
        ]
    }

    private func willSleep() {
        guard let model, model.phase != .idle else { return }
        model.stopForSleep()
        Log.recording.info("screen recording stopped for sleep")
    }

    /// Whether quitting has a recording to finish first, and if so, finishes it. The caller answers
    /// the system when this returns.
    var needsToFinishBeforeQuitting: Bool {
        guard let model else { return false }
        return model.holdsAFile && !isSystemQuitting
    }

    func finishBeforeQuitting() async {
        await model?.finishBeforeQuitting()
    }
}
