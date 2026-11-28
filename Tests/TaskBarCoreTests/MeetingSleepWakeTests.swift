import Foundation
import Testing
@testable import TaskBarCore

@Suite("Sleep and wake")
struct SleepWakePolicyTests {
    private let evening = referenceDate

    private func later(_ seconds: TimeInterval) -> Date { evening.addingTimeInterval(seconds) }

    @Test func aRecordingIsPausedAtSleepAndResumedAfterAShortWake() {
        var policy = SleepWakePolicy()
        let pauses = policy.willSleep(phase: .recording, at: evening)
        #expect(pauses)
        #expect(policy.pausedForSleep)
        #expect(policy.didWake(at: later(120)) == .resume)
        let resumes = policy.resumeIsDue(phase: .paused)
        #expect(resumes)
        #expect(!policy.pausedForSleep)
    }

    @Test func aMeetingThePersonPausedStaysPaused() {
        var policy = SleepWakePolicy()
        let pauses = policy.willSleep(phase: .paused, at: evening)
        #expect(!pauses)
        #expect(policy.didWake(at: later(120)) == .nothing)
        let resumes = policy.resumeIsDue(phase: .paused)
        #expect(!resumes)
    }

    @Test func nothingHappensWithoutALiveMeeting() {
        for phase in [MeetingPhase.idle, .preparing, .done] {
            var policy = SleepWakePolicy()
            let pauses = policy.willSleep(phase: phase, at: evening)
            #expect(!pauses)
            #expect(policy.didWake(at: later(8 * 3600)) == .nothing)
        }
    }

    @Test func aMeetingResumedOrStoppedInTheMeantimeIsLeftAlone() {
        var resumedByPerson = SleepWakePolicy()
        _ = resumedByPerson.willSleep(phase: .recording, at: evening)
        let resumesAgain = resumedByPerson.resumeIsDue(phase: .recording)
        #expect(!resumesAgain)
        #expect(!resumedByPerson.pausedForSleep)

        var stoppedByPerson = SleepWakePolicy()
        _ = stoppedByPerson.willSleep(phase: .recording, at: evening)
        let resumesStopped = stoppedByPerson.resumeIsDue(phase: .done)
        #expect(!resumesStopped)
    }

    @Test func aResumeHappensOnlyOnce() {
        var policy = SleepWakePolicy()
        _ = policy.willSleep(phase: .recording, at: evening)
        let first = policy.resumeIsDue(phase: .paused)
        let second = policy.resumeIsDue(phase: .paused)
        #expect(first)
        #expect(!second)
    }

    @Test func theRecordingWaitsAMomentForTheAudioDevices() {
        #expect(SleepWakePolicy.resumeDelay == 2)
    }

    @Test func aSleepOfTenMinutesOrLessStillResumesByItself() {
        var policy = SleepWakePolicy()
        _ = policy.willSleep(phase: .recording, at: evening)
        #expect(policy.didWake(at: later(SleepWakePolicy.longSleep)) == .resume)
        #expect(policy.pausedForSleep)
        #expect(SleepWakePolicy.longSleep == 600)
    }

    @Test func aLongerSleepLeavesTheMeetingPausedAndSaysForHowLong() {
        var policy = SleepWakePolicy()
        _ = policy.willSleep(phase: .recording, at: evening)
        let wake = policy.didWake(at: later(SleepWakePolicy.longSleep + 1))
        #expect(wake == .stayPaused(asleepFor: 601))
        // Nothing is left to undo, so a late timer cannot resume it.
        #expect(!policy.pausedForSleep)
        let resumes = policy.resumeIsDue(phase: .paused)
        #expect(!resumes)
    }

    @Test func aNightAsleepIsMeasuredFromTheEvening() {
        var policy = SleepWakePolicy()
        _ = policy.willSleep(phase: .recording, at: evening)
        // A second sleep before anything resumed it (a brief wake in the night) changes nothing:
        // the meeting is already paused for sleep, so the policy is not asked to pause again.
        let pausesAgain = policy.willSleep(phase: .paused, at: later(4 * 3600))
        #expect(!pausesAgain)
        #expect(policy.didWake(at: later(8 * 3600)) == .stayPaused(asleepFor: 8 * 3600))
    }

    @Test func aClockThatWentBackwardsCountsAsAShortSleep() {
        var policy = SleepWakePolicy()
        _ = policy.willSleep(phase: .recording, at: evening)
        #expect(policy.didWake(at: later(-3600)) == .resume)
    }

    @Test func theNoticeSaysHowLongTheMacSlept() {
        #expect(SleepWakePolicy.durationText(12 * 60) == "12 min")
        #expect(SleepWakePolicy.durationText(601) == "10 min")
        #expect(SleepWakePolicy.durationText(60 * 60) == "1 h")
        #expect(SleepWakePolicy.durationText(80 * 60) == "1 h 20 min")
        #expect(SleepWakePolicy.durationText(8 * 3600 + 10 * 60) == "8 h")
        #expect(SleepWakePolicy.durationText(8 * 3600) == "8 h")
        #expect(SleepWakePolicy.durationText(63 * 3600) == "3 days")
        #expect(SleepWakePolicy.pausedNotice(asleepFor: 8 * 3600) == "Paused while your Mac slept (8 h).")
    }
}
