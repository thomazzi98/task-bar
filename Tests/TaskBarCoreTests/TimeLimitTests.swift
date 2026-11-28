import Foundation
import Testing
@testable import TaskBarCore

@Suite("Time limit")
struct TimeLimitTests {
    @Test func workThatFinishesInTimeReturnsItsResult() async {
        let result = await TimeLimit.run(within: .seconds(5)) { 42 }
        #expect(result == 42)
    }

    @Test func workThatTakesTooLongReturnsNil() async {
        let started = ContinuousClock.now
        let result = await TimeLimit.run(within: .milliseconds(50)) { () -> Int in
            try? await Task.sleep(for: .seconds(30))
            return 1
        }
        #expect(result == nil)
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func workThatIgnoresCancellationDoesNotHoldTheCallerUp() async {
        // A framework call that has hung does not notice it was cancelled. A blocking sleep stands
        // in for it, on its own thread so the test's pool is not starved.
        let started = ContinuousClock.now
        let result = await TimeLimit.run(within: .milliseconds(50)) { () -> Int in
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    Thread.sleep(forTimeInterval: 1.0)
                    continuation.resume(returning: 7)
                }
            }
        }
        #expect(result == nil)
        #expect(ContinuousClock.now - started < .seconds(0.9))
    }

    @Test func aFailureValueIsReturnedLikeAnyOther() async {
        let result = await TimeLimit.run(within: .seconds(5)) { false }
        #expect(result == false)
    }

    @Test func theLosingTimerIsCancelledSoNothingLingers() async {
        // Many quick runs in a row each leave nothing behind that could resume twice.
        for index in 0..<200 {
            let result = await TimeLimit.run(within: .seconds(60)) { index }
            #expect(result == index)
        }
    }
}
