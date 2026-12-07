import Darwin
import Foundation

/// A process told apart from any other that may later be given the same id: the id and the moment it
/// started. A signal is only ever sent to the process that was meant, never to a stranger that
/// happens to carry a recycled number.
public struct ProcessIdentity: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        /// It was gone within the grace period.
        case exited
        /// It was still there after the grace period and `SIGKILL` ended it.
        case killed
        /// It is still there after `SIGKILL`: not something a signal can fix.
        case survived
    }

    public let processIdentifier: Int32
    private let startSeconds: UInt64
    private let startMicroseconds: UInt64

    /// The identity of the live process `processIdentifier`, or nil when there is none. Never the
    /// identity of `launchd` or of this process.
    public init?(processIdentifier: Int32) {
        guard processIdentifier > 1, processIdentifier != getpid(),
              let state = Self.state(of: processIdentifier), !state.isZombie
        else { return nil }
        self.processIdentifier = processIdentifier
        startSeconds = state.startSeconds
        startMicroseconds = state.startMicroseconds
    }

    /// For tests: an identity with a start time of its own, as a recycled id would have.
    init(processIdentifier: Int32, startSeconds: UInt64, startMicroseconds: UInt64) {
        self.processIdentifier = processIdentifier
        self.startSeconds = startSeconds
        self.startMicroseconds = startMicroseconds
    }

    /// The same process is still there and has not ended (an ended one that nobody has collected yet
    /// is not running).
    public var isRunning: Bool {
        guard let state = Self.state(of: processIdentifier), !state.isZombie else { return false }
        return state.startSeconds == startSeconds && state.startMicroseconds == startMicroseconds
    }

    /// Sends `signal` to the process if it is still the one this identity names. False when it is not.
    @discardableResult
    public func send(_ signal: Int32) -> Bool {
        guard isRunning else { return false }
        return kill(processIdentifier, signal) == 0
    }

    /// Waits up to `grace` seconds for the process to end by itself, then sends it `SIGKILL`. Only
    /// meant for a process that has just been asked to stop: it checks a few dozen times a second
    /// for as long as that takes, and never otherwise.
    public func forceStop(after grace: TimeInterval) async -> Outcome {
        if await waitUntilGone(within: grace) { return .exited }
        send(SIGKILL)
        return await waitUntilGone(within: 1) ? .killed : .survived
    }

    /// `forceStop(after:)` for a caller that cannot wait asynchronously: the app quitting.
    public func forceStopBlocking(after grace: TimeInterval) -> Outcome {
        if waitBlockingUntilGone(within: grace) { return .exited }
        send(SIGKILL)
        return waitBlockingUntilGone(within: 1) ? .killed : .survived
    }

    // MARK: Waiting

    private static let pollInterval: TimeInterval = 0.025

    private func waitUntilGone(within grace: TimeInterval) async -> Bool {
        let deadline = DispatchTime.now() + grace
        while isRunning {
            if DispatchTime.now() >= deadline { return false }
            // Not `Task.sleep`: a stop that runs inside a cancelled task must still wait.
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.pollInterval) {
                    continuation.resume()
                }
            }
        }
        return true
    }

    private func waitBlockingUntilGone(within grace: TimeInterval) -> Bool {
        let deadline = DispatchTime.now() + grace
        while isRunning {
            if DispatchTime.now() >= deadline { return false }
            usleep(UInt32(Self.pollInterval * 1_000_000))
        }
        return true
    }

    // MARK: Process table

    private struct State {
        var startSeconds: UInt64
        var startMicroseconds: UInt64
        var isZombie: Bool
    }

    private static func state(of processIdentifier: Int32) -> State? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(processIdentifier, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return State(
            startSeconds: info.pbi_start_tvsec,
            startMicroseconds: info.pbi_start_tvusec,
            isZombie: info.pbi_status == UInt32(SZOMB)
        )
    }
}
