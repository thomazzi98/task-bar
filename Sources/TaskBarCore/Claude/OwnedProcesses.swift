import Foundation

/// The Claude Code processes this app started itself.
///
/// Every running Claude Code process advertises itself in `~/.claude/sessions`, so the meeting
/// assistant's own background process would show up in the Agents tab and count toward its badge
/// as if the user were driving it. The scanner asks here and leaves those out. A session the user
/// later resumes in a terminal is a different process and shows up normally.
public enum OwnedProcesses {
    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var pids = Set<Int32>()

        func insert(_ pid: Int32) { lock.withLock { _ = pids.insert(pid) } }
        func remove(_ pid: Int32) { lock.withLock { _ = pids.remove(pid) } }
        func contains(_ pid: Int32) -> Bool { lock.withLock { pids.contains(pid) } }
        func all() -> [Int32] { lock.withLock { Array(pids) } }
    }

    private static let registry = Registry()

    public static func insert(_ pid: Int32) { registry.insert(pid) }
    public static func remove(_ pid: Int32) { registry.remove(pid) }
    public static func contains(_ pid: Int32) -> Bool { registry.contains(pid) }

    /// Asks every process still registered to end. For the app's way out: a summary being written
    /// runs in a process of its own, and nothing else stops it when the app quits. A process is
    /// taken off the list when it exits, so only live ones are signalled.
    public static func terminateAll(using send: (Int32) -> Void = { _ = kill($0, SIGTERM) }) {
        for pid in registry.all() { send(pid) }
    }
}
