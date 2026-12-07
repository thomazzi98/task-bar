import Foundation
import Testing
@testable import TaskBarCore

/// Serialized, and the only suite that makes a `RecordingActivity`: the count of live ones is the
/// process's, and another test making one would change what is counted here.
@Suite("Screen recording: App Nap activity", .serialized)
struct ScreenRecordingActivityTests {
    /// What the system would have been asked, kept by hand.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var begun: [String] = []
        private(set) var ended = 0

        func began(_ reason: String) {
            lock.lock()
            begun.append(reason)
            lock.unlock()
        }

        func ending() {
            lock.lock()
            ended += 1
            lock.unlock()
        }
    }

    private func system(_ log: Log) -> RecordingActivity.System {
        RecordingActivity.System(
            begin: { reason in
                log.began(reason)
                return NSObject()
            },
            end: { _ in log.ending() }
        )
    }

    @Test func theActivityBeginsWhenItIsMadeAndEndsOnce() {
        let log = Log()
        let before = RecordingActivity.liveCount
        let activity = RecordingActivity(reason: "Recording the screen", system: system(log))
        #expect(activity.isHeld)
        #expect(log.begun == ["Recording the screen"])
        #expect(RecordingActivity.liveCount == before + 1)

        activity.end()
        #expect(!activity.isHeld)
        #expect(log.ended == 1)
        #expect(RecordingActivity.liveCount == before)
    }

    @Test func endingTwiceEndsItOnce() {
        let log = Log()
        let before = RecordingActivity.liveCount
        let activity = RecordingActivity(reason: "r", system: system(log))
        activity.end()
        activity.end()
        #expect(log.ended == 1)
        #expect(RecordingActivity.liveCount == before)
    }

    @Test func anActivityThatIsForgottenEndsWhenItGoesAway() {
        let log = Log()
        let before = RecordingActivity.liveCount
        do {
            let forgotten = RecordingActivity(reason: "r", system: system(log))
            #expect(forgotten.isHeld)
            #expect(RecordingActivity.liveCount == before + 1)
        }
        #expect(log.ended == 1)
        #expect(RecordingActivity.liveCount == before)
    }

    @Test func eachActivityEndsOnItsOwn() {
        let log = Log()
        let before = RecordingActivity.liveCount
        let first = RecordingActivity(reason: "a", system: system(log))
        let second = RecordingActivity(reason: "b", system: system(log))
        #expect(RecordingActivity.liveCount == before + 2)
        first.end()
        #expect(RecordingActivity.liveCount == before + 1)
        #expect(second.isHeld)
        second.end()
        #expect(RecordingActivity.liveCount == before)
    }

    @Test func theSystemOneBeginsAndEndsARealActivity() {
        let before = RecordingActivity.liveCount
        let activity = RecordingActivity(reason: "A test of the App Nap activity")
        #expect(activity.isHeld)
        #expect(RecordingActivity.liveCount == before + 1)
        activity.end()
        #expect(RecordingActivity.liveCount == before)
    }
}
