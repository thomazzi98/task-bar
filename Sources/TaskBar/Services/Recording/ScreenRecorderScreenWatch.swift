import AppKit
import Foundation
import TaskBarCore

/// Listens, while a recording runs, for the screen going dark: the display sleeping and waking
/// (`NSWorkspace`) and the session being locked and unlocked (the distributed notifications the
/// login window posts). Nothing here polls: it only hears what the system says.
///
/// The handler is told on whatever thread the notification arrives on, which in practice is the main
/// one, with the time on the capture clock. It is formed here, outside any actor, because the
/// notification centers call it from their own threads.
@available(macOS 15.0, *)
final class ScreenRecorderScreenWatch: @unchecked Sendable {
    typealias Handler = @Sendable (ScreenDarkness.Event, TimeInterval) -> Void

    private let lock = NSLock()
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    /// Starts listening. Calling it again does nothing until `stop()`.
    func start(_ handler: @escaping Handler) {
        lock.lock()
        defer { lock.unlock() }
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        func listen(_ center: NotificationCenter, _ name: Notification.Name, _ event: ScreenDarkness.Event) {
            let token = center.addObserver(forName: name, object: nil, queue: nil) { _ in
                handler(event, ScreenRecorderPipeline.hostSeconds())
            }
            observers.append((center, token))
        }
        listen(workspace, NSWorkspace.screensDidSleepNotification, .displaysSlept)
        listen(workspace, NSWorkspace.screensDidWakeNotification, .displaysWoke)
        listen(distributed, Notification.Name("com.apple.screenIsLocked"), .locked)
        listen(distributed, Notification.Name("com.apple.screenIsUnlocked"), .unlocked)
    }

    /// Stops listening. Safe to call again.
    func stop() {
        lock.lock()
        let taken = observers
        observers = []
        lock.unlock()
        for observer in taken { observer.center.removeObserver(observer.token) }
    }

    deinit {
        stop()
    }
}
