import Foundation
import Testing
@testable import TaskBarCore

@Suite("Whisper server lifetime")
struct WhisperServerLifetimeTests {
    private func verdict(_ lifetime: WhisperServerLifetime, at time: TimeInterval, pending: Int = 0) -> WhisperServerLifetime.Verdict {
        lifetime.verdict(at: time, pendingRequests: pending)
    }

    @Test func aServerNothingEverUsedIsNotNeeded() {
        let lifetime = WhisperServerLifetime()
        #expect(verdict(lifetime, at: 100) == .unneeded)
    }

    @Test func theDefaultsAreAMinuteAfterADictationAndTenMinutesWhileOneIsOpen() {
        #expect(WhisperServerLifetime.defaultDictationLinger == 60)
        #expect(WhisperServerLifetime.defaultOpenDictationLimit == 660)
        #expect(WhisperServerLifetime().dictationLinger == 60)
    }

    @Test func aMeetingNeedsItFromBeginToEnd() {
        var lifetime = WhisperServerLifetime()
        lifetime.beginMeeting()
        #expect(lifetime.isMeetingActive)
        #expect(verdict(lifetime, at: 1) == .needed)
        #expect(verdict(lifetime, at: 100_000) == .needed)
        lifetime.endMeeting()
        #expect(!lifetime.isMeetingActive)
        #expect(verdict(lifetime, at: 100_001) == .unneeded)
    }

    @Test func aRequestWaitingNeedsItWhateverElseIsTrue() {
        let lifetime = WhisperServerLifetime()
        #expect(verdict(lifetime, at: 5, pending: 1) == .needed)
        #expect(verdict(lifetime, at: 5, pending: 0) == .unneeded)
    }

    @Test func aDictationThatEndsWithoutARequestLetsTheServerGoAMinuteLater() {
        // An empty dictation, a keystroke in the field, a recogniser that failed to start: the server
        // was warmed for it and no request will ever come.
        var lifetime = WhisperServerLifetime()
        lifetime.dictationWarmed(at: 10)
        #expect(lifetime.hasOpenDictation)

        let ended = lifetime.dictationEnded(at: 14)
        #expect(ended)
        #expect(!lifetime.hasOpenDictation)
        #expect(verdict(lifetime, at: 14) == .lingering(until: 74))
        #expect(verdict(lifetime, at: 73.9) == .lingering(until: 74))
        #expect(verdict(lifetime, at: 74) == .unneeded)
    }

    @Test func aDictationStillBeingSpokenKeepsTheServerAsLongAsItLasts() {
        var lifetime = WhisperServerLifetime()
        lifetime.dictationWarmed(at: 10)
        // Five minutes of talking is well past the linger: the server is not stopped under the person.
        #expect(verdict(lifetime, at: 310) == .lingering(until: 670))
        lifetime.dictationEnded(at: 310)
        #expect(verdict(lifetime, at: 311) == .lingering(until: 370))
    }

    @Test func aDictationThatNeverReportsItsEndCostsABoundedTime() {
        var lifetime = WhisperServerLifetime()
        lifetime.dictationWarmed(at: 0)
        #expect(verdict(lifetime, at: 659) == .lingering(until: 660))
        #expect(verdict(lifetime, at: 660) == .unneeded)
    }

    @Test func aRequestForADictationClosesItAndTheLingerCountsFromTheRequest() {
        var lifetime = WhisperServerLifetime()
        lifetime.dictationWarmed(at: 0)
        lifetime.dictationUsed(at: 20)
        #expect(!lifetime.hasOpenDictation)
        #expect(verdict(lifetime, at: 21) == .lingering(until: 80))
        // A request that was not preceded by a warm-up counts the same.
        var cold = WhisperServerLifetime()
        cold.dictationUsed(at: 50)
        #expect(verdict(cold, at: 51) == .lingering(until: 110))
    }

    @Test func endingADictationThatNeverWarmedTheServerChangesNothing() {
        var lifetime = WhisperServerLifetime()
        let neverWarmed = lifetime.dictationEnded(at: 5)
        #expect(!neverWarmed)
        #expect(verdict(lifetime, at: 6) == .unneeded)

        // And ending one twice counts the first time only.
        lifetime.dictationWarmed(at: 10)
        let first = lifetime.dictationEnded(at: 12)
        #expect(first)
        let second = lifetime.dictationEnded(at: 40)
        #expect(!second)
        #expect(verdict(lifetime, at: 41) == .lingering(until: 72))
    }

    @Test func aMeetingKeepsTheServerAndOneThatEndedStillHonoursTheLastDictation() {
        var lifetime = WhisperServerLifetime()
        lifetime.beginMeeting()
        lifetime.dictationWarmed(at: 100)
        lifetime.dictationEnded(at: 103)
        #expect(verdict(lifetime, at: 5_000) == .needed)

        lifetime.endMeeting()
        #expect(verdict(lifetime, at: 5_000) == .unneeded)

        var recent = WhisperServerLifetime()
        recent.beginMeeting()
        recent.dictationUsed(at: 100)
        recent.endMeeting()
        #expect(verdict(recent, at: 130) == .lingering(until: 160))
    }

    @Test func aPausedMeetingHoldsTheServerForFiveMinutesAndNoLonger() {
        #expect(WhisperServerLifetime.defaultPauseLinger == 300)
        var lifetime = WhisperServerLifetime()
        lifetime.beginMeeting()
        lifetime.pauseMeeting(at: 1_000)
        #expect(lifetime.isMeetingActive)
        #expect(lifetime.isMeetingPaused)
        #expect(verdict(lifetime, at: 1_000) == .lingering(until: 1_300))
        #expect(verdict(lifetime, at: 1_299) == .lingering(until: 1_300))
        #expect(verdict(lifetime, at: 1_300) == .unneeded)
        #expect(verdict(lifetime, at: 9_000) == .unneeded)
    }

    @Test func resumingNeedsTheServerAgainWhetherOrNotItWasStopped() {
        var lifetime = WhisperServerLifetime()
        lifetime.beginMeeting()
        lifetime.pauseMeeting(at: 0)
        #expect(verdict(lifetime, at: 600) == .unneeded)

        lifetime.resumeMeeting()
        #expect(!lifetime.isMeetingPaused)
        #expect(verdict(lifetime, at: 601) == .needed)

        // And a second pause counts from its own start, not from the first.
        lifetime.pauseMeeting(at: 700)
        #expect(verdict(lifetime, at: 701) == .lingering(until: 1_000))
    }

    @Test func pausingTwiceKeepsTheFirstPause() {
        var lifetime = WhisperServerLifetime()
        lifetime.beginMeeting()
        lifetime.pauseMeeting(at: 10)
        lifetime.pauseMeeting(at: 200)
        #expect(verdict(lifetime, at: 11) == .lingering(until: 310))
    }

    @Test func aMeetingThatIsNotRecordingCannotBePaused() {
        var lifetime = WhisperServerLifetime()
        lifetime.pauseMeeting(at: 5)
        #expect(!lifetime.isMeetingPaused)
        #expect(verdict(lifetime, at: 6) == .unneeded)

        lifetime.beginMeeting()
        lifetime.pauseMeeting(at: 5)
        lifetime.endMeeting()
        #expect(!lifetime.isMeetingPaused)
        #expect(verdict(lifetime, at: 6) == .unneeded)
    }

    @Test func aRequestStillWaitingWhenTheMeetingIsPausedKeepsTheServerUntilItIsAnswered() {
        var lifetime = WhisperServerLifetime()
        lifetime.beginMeeting()
        lifetime.pauseMeeting(at: 0)
        // The last segments finalised as the pause began are still being rewritten.
        #expect(verdict(lifetime, at: 1_000, pending: 2) == .needed)
        #expect(verdict(lifetime, at: 1_000, pending: 0) == .unneeded)
    }

    @Test func aDictationDuringAPauseHoldsTheServerAsLongAsEitherWould() {
        var lifetime = WhisperServerLifetime()
        lifetime.beginMeeting()
        lifetime.pauseMeeting(at: 0)
        lifetime.dictationUsed(at: 290)
        #expect(verdict(lifetime, at: 295) == .lingering(until: 350))
        #expect(verdict(lifetime, at: 350) == .unneeded)
    }

    @Test func theDelayCanBeChosenForACheck() {
        var lifetime = WhisperServerLifetime(dictationLinger: 4)
        lifetime.dictationWarmed(at: 0)
        lifetime.dictationEnded(at: 1)
        #expect(verdict(lifetime, at: 2) == .lingering(until: 5))
        #expect(verdict(lifetime, at: 5) == .unneeded)
        // An open dictation is never held for less than the linger.
        #expect(WhisperServerLifetime(dictationLinger: 100, openDictationLimit: 10).openDictationLimit == 100)

        var paused = WhisperServerLifetime(pauseLinger: 3)
        paused.beginMeeting()
        paused.pauseMeeting(at: 10)
        #expect(verdict(paused, at: 12) == .lingering(until: 13))
        #expect(verdict(paused, at: 13) == .unneeded)
    }
}
