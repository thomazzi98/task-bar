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
        let result = await TimeLimit.run(within: .milliseconds(50)) { () -> Int in
            try? await Task.sleep(for: .seconds(30))
            return 1
        }
        #expect(result == nil)
    }

    @Test func workThatIgnoresCancellationDoesNotHoldTheCallerUp() async {
        // A framework call that has hung does not notice it was cancelled. Here it stays blocked
        // until the test lets it go, which only happens after `run` has returned: if `run` waited
        // for the work, the safety timeout below would let the work finish with 7 first, and the
        // result would not be nil. No elapsed time is measured, so a loaded machine cannot fail it.
        let release = DispatchSemaphore(value: 0)
        let result = await TimeLimit.run(within: .milliseconds(50)) { () -> Int in
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    _ = release.wait(timeout: .now() + 20)
                    continuation.resume(returning: 7)
                }
            }
        }
        release.signal()
        #expect(result == nil)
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
