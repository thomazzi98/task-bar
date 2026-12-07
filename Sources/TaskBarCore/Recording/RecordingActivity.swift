import Foundation

/// Keeps the process out of App Nap while a recording runs.
///
/// TaskBar is an accessory app with no window during a recording, and ScreenCaptureKit's callbacks
/// are not audio I/O of this process, so the system is free to coalesce the recorder's timer and
/// lower its queue's priority after a few minutes: pictures dropped, audio arriving late. An activity
/// of the user-initiated kind says the work matters. It does not keep the display or the Mac awake.
///
/// The activity begins when this is made and ends once, by `end()` or when the object goes away,
/// which is what makes it safe to forget on a path that gives up. `liveCount` is how many are held
/// right now, for a test or a developer report to show that none is left behind.
public final class RecordingActivity: @unchecked Sendable {
    /// What starts and stops an activity. The system's own by default; tests pass counters.
    public struct System: Sendable {
        public var begin: @Sendable (String) -> any NSObjectProtocol
        public var end: @Sendable (any NSObjectProtocol) -> Void

        public init(
            begin: @escaping @Sendable (String) -> any NSObjectProtocol,
            end: @escaping @Sendable (any NSObjectProtocol) -> Void
        ) {
            self.begin = begin
            self.end = end
        }

        public static let process = System(
            begin: { reason in
                ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: reason)
            },
            end: { token in ProcessInfo.processInfo.endActivity(token) }
        )
    }

    private static let held = HeldCount()

    /// Activities begun by any `RecordingActivity` and not ended yet.
    public static var liveCount: Int { held.value }

    private let lock = NSLock()
    private var token: (any NSObjectProtocol)?
    private let system: System

    public init(reason: String, system: System = .process) {
        self.system = system
        token = system.begin(reason)
        Self.held.add(1)
    }

    deinit {
        end()
    }

    public var isHeld: Bool {
        lock.lock()
        defer { lock.unlock() }
        return token != nil
    }

    /// Ends the activity. Safe to call again.
    public func end() {
        lock.lock()
        let token = token
        self.token = nil
        lock.unlock()
        guard let token else { return }
        system.end(token)
        Self.held.add(-1)
    }
}

private final class HeldCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func add(_ amount: Int) {
        lock.lock()
        count += amount
        lock.unlock()
    }
}
