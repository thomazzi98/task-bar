import Testing
@testable import TaskBarCore

@Suite("System audio watch")
struct SystemAudioWatchTests {
    @Test func aQuietMacIsNeverAStall() {
        // A recording started before the call: nothing plays, so nothing arrives, for minutes.
        var watch = SystemAudioWatch()
        for _ in 0..<40 {
            #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: false) == .none)
        }
        #expect(!watch.isStalled)
    }

    @Test func audioThatFlowsIsNeverAStall() {
        var watch = SystemAudioWatch()
        for _ in 0..<10 {
            #expect(watch.check(callbacksArrived: true, anotherProcessIsPlaying: true) == .none)
        }
        // The device can keep calling back for a moment after the last process stopped.
        #expect(watch.check(callbacksArrived: true, anotherProcessIsPlaying: false) == .none)
    }

    @Test func somethingPlayingAndNothingArrivingIsAStallOnTheSecondCheck() {
        var watch = SystemAudioWatch()
        // The other process may have started just before the first check.
        #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: true) == .none)
        #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: true) == .stalled)
        #expect(watch.isStalled)
        // Said once, not on every check.
        #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: true) == .none)
    }

    @Test func aSingleSilentCheckBetweenFlowingOnesDoesNotCount() {
        var watch = SystemAudioWatch()
        #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: true) == .none)
        #expect(watch.check(callbacksArrived: true, anotherProcessIsPlaying: true) == .none)
        #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: true) == .none)
        #expect(!watch.isStalled)
    }

    @Test func aStallEndsWhenAudioFlowsAgain() {
        var watch = SystemAudioWatch()
        _ = watch.check(callbacksArrived: false, anotherProcessIsPlaying: true)
        #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: true) == .stalled)
        #expect(watch.check(callbacksArrived: true, anotherProcessIsPlaying: true) == .recovered)
        #expect(!watch.isStalled)
        #expect(watch.check(callbacksArrived: true, anotherProcessIsPlaying: true) == .none)
    }

    @Test func aStallIsWithdrawnWhenTheMacGoesQuietAndSaidAgainIfItShowsAgain() {
        var watch = SystemAudioWatch()
        _ = watch.check(callbacksArrived: false, anotherProcessIsPlaying: true)
        #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: true) == .stalled)
        #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: false) == .recovered)
        #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: true) == .none)
        #expect(watch.check(callbacksArrived: false, anotherProcessIsPlaying: true) == .stalled)
    }
}
