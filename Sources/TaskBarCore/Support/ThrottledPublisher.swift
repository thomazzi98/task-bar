import Foundation

/// Passes a stream of values on at most ten times a second, with a last delivery after the stream
/// goes quiet, so the final words never wait for an event that does not come.
///
/// The first value of a burst is delivered at once, the ones that follow within the interval are
/// held and only the latest is delivered when the interval is over. Streamed answers and summaries
/// go through it, so the interface is not redrawn for every token.
@MainActor
public final class ThrottledPublisher<Value: Sendable> {
    private let interval: Duration
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async throws -> Void
    private let publish: @MainActor (Value) -> Void
    private var pending: Value?
    private var lastPublish: ContinuousClock.Instant?
    private var trailing: Task<Void, Never>?

    /// - Parameters:
    ///   - now: The clock, and
    ///   - sleep: the wait before the trailing delivery. Both are replaced only by a test, which
    ///     moves time by hand.
    public init(
        interval: Duration = .milliseconds(100),
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        publish: @escaping @MainActor (Value) -> Void
    ) {
        self.interval = interval
        self.now = now
        self.sleep = sleep
        self.publish = publish
    }

    public func submit(_ value: Value) {
        pending = value
        guard let last = lastPublish else { return flush() }
        let elapsed = last.duration(to: now())
        if elapsed >= interval {
            flush()
        } else if trailing == nil {
            trailing = Task { [weak self, sleep, wait = interval - elapsed] in
                try? await sleep(wait)
                guard !Task.isCancelled else { return }
                self?.flush()
            }
        }
    }

    /// Delivers what is held, now.
    public func flush() {
        trailing?.cancel()
        trailing = nil
        guard let value = pending else { return }
        pending = nil
        lastPublish = now()
        publish(value)
    }
}
