import Foundation
import Testing
@testable import TaskBarCore

/// Time moved by hand: a clock that only advances when told to, and a sleep that only ends when told to.
private final class ManualTime: @unchecked Sendable {
    private let lock = NSLock()
    private let origin = ContinuousClock.now
    private var elapsed: Duration = .zero
    private var waiters: [CheckedContinuation<Void, any Error>] = []
    private(set) var requestedWaits: [Duration] = []

    var now: ContinuousClock.Instant { lock.withLock { origin.advanced(by: elapsed) } }

    func advance(by duration: Duration) {
        lock.withLock { elapsed += duration }
    }

    func sleep(_ duration: Duration) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    requestedWaits.append(duration)
                    waiters.append(continuation)
                }
            }
        } onCancel: {
            let pending = lock.withLock { () -> [CheckedContinuation<Void, any Error>] in
                defer { waiters = [] }
                return waiters
            }
            for waiter in pending { waiter.resume(throwing: CancellationError()) }
        }
    }

    /// Ends every sleep that is waiting, as the wait running out would.
    func endSleeps() {
        let pending = lock.withLock { () -> [CheckedContinuation<Void, any Error>] in
            defer { waiters = [] }
            return waiters
        }
        for waiter in pending { waiter.resume() }
    }

    var isSleeping: Bool { lock.withLock { !waiters.isEmpty } }
}

@Suite("Throttled publishing")
@MainActor
struct ThrottledPublisherTests {
    private final class Delivered {
        var values: [String] = []
    }

    private func make(_ time: ManualTime, into delivered: Delivered) -> ThrottledPublisher<String> {
        ThrottledPublisher(
            interval: .milliseconds(100),
            now: { time.now },
            sleep: { try await time.sleep($0) },
            publish: { delivered.values.append($0) }
        )
    }

    /// Lets the trailing task reach its sleep, which it does on the main actor once this yields.
    private func settle(_ time: ManualTime) async {
        for _ in 0..<50 where !time.isSleeping { await Task.yield() }
    }

    @Test func theFirstValueIsDeliveredAtOnce() {
        let time = ManualTime()
        let delivered = Delivered()
        let publisher = make(time, into: delivered)
        publisher.submit("a")
        #expect(delivered.values == ["a"])
    }

    @Test func valuesInsideTheIntervalAreHeldAndOnlyTheLatestComesLast() async {
        let time = ManualTime()
        let delivered = Delivered()
        let publisher = make(time, into: delivered)
        publisher.submit("a")
        time.advance(by: .milliseconds(30))
        publisher.submit("b")
        time.advance(by: .milliseconds(30))
        publisher.submit("c")
        #expect(delivered.values == ["a"])

        // The trailing delivery waits for what is left of the interval, once, however many were held.
        await settle(time)
        #expect(time.requestedWaits == [.milliseconds(70)])
        time.advance(by: .milliseconds(70))
        time.endSleeps()
        for _ in 0..<50 where delivered.values.count < 2 { await Task.yield() }
        #expect(delivered.values == ["a", "c"])
    }

    @Test func aValueAfterTheIntervalIsDeliveredAtOnce() {
        let time = ManualTime()
        let delivered = Delivered()
        let publisher = make(time, into: delivered)
        publisher.submit("a")
        time.advance(by: .milliseconds(100))
        publisher.submit("b")
        #expect(delivered.values == ["a", "b"])
    }

    @Test func flushDeliversWhatIsHeldNowAndTheTrailingDeliveryDoesNotRepeatIt() async {
        let time = ManualTime()
        let delivered = Delivered()
        let publisher = make(time, into: delivered)
        publisher.submit("a")
        time.advance(by: .milliseconds(10))
        publisher.submit("b")
        await settle(time)

        publisher.flush()
        #expect(delivered.values == ["a", "b"])

        // The trailing task was cancelled with the flush, so ending its sleep delivers nothing.
        time.endSleeps()
        for _ in 0..<20 { await Task.yield() }
        #expect(delivered.values == ["a", "b"])
    }

    @Test func flushWithNothingHeldDeliversNothing() {
        let time = ManualTime()
        let delivered = Delivered()
        let publisher = make(time, into: delivered)
        publisher.flush()
        publisher.submit("a")
        publisher.flush()
        #expect(delivered.values == ["a"])
    }
}
