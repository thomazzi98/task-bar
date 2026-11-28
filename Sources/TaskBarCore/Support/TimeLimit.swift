import Foundation

/// Waiting for something that may never answer.
public enum TimeLimit {
    /// Runs `work` and returns its result, or nil once `limit` has passed without one.
    ///
    /// `work` is cancelled when the limit passes, but it is not waited for: a call into a framework
    /// that has hung usually ignores cancellation, and waiting for it would be the hang this exists
    /// to get past. Whatever it was doing is abandoned, not undone, so it must be safe to leave
    /// running and its result must be safe to lose.
    public static func run<Value: Sendable>(
        within limit: Duration,
        _ work: @escaping @Sendable () async -> Value
    ) async -> Value? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Value?, Never>) in
            let race = Race(continuation)
            race.add(Task {
                race.finish(with: await work())
            })
            race.add(Task {
                try? await Task.sleep(for: limit)
                race.finish(with: nil)
            })
        }
    }

    /// Resumes the continuation once, with whichever of the two results arrives first, and stops
    /// the other.
    private final class Race<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Value?, Never>?
        private var tasks: [Task<Void, Never>] = []

        init(_ continuation: CheckedContinuation<Value?, Never>) {
            self.continuation = continuation
        }

        func add(_ task: Task<Void, Never>) {
            lock.lock()
            let isOver = continuation == nil
            if !isOver { tasks.append(task) }
            lock.unlock()
            // The race was decided before this task was registered (the work was instant).
            if isOver { task.cancel() }
        }

        func finish(with value: Value?) {
            lock.lock()
            let pending = continuation
            continuation = nil
            let losers = tasks
            tasks = []
            lock.unlock()
            guard let pending else { return }
            pending.resume(returning: value)
            for task in losers { task.cancel() }
        }
    }
}
