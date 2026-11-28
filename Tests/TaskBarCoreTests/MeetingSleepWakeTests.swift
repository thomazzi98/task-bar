import Foundation
import Testing
@testable import TaskBarCore

@Suite("Sleep and wake")
struct SleepWakePolicyTests {
    @Test func aRecordingIsPausedAtSleepAndResumedAfterWake() {
        var policy = SleepWakePolicy()
        let pauses = policy.willSleep(phase: .recording)
        #expect(pauses)
        #expect(policy.pausedForSleep)
        #expect(policy.didWake())
        let resumes = policy.resumeIsDue(phase: .paused)
        #expect(resumes)
        #expect(!policy.pausedForSleep)
    }

    @Test func aMeetingThePersonPausedStaysPaused() {
        var policy = SleepWakePolicy()
        let pauses = policy.willSleep(phase: .paused)
        #expect(!pauses)
        #expect(!policy.didWake())
        let resumes = policy.resumeIsDue(phase: .paused)
        #expect(!resumes)
    }

    @Test func nothingHappensWithoutALiveMeeting() {
        for phase in [MeetingPhase.idle, .preparing, .summarizing, .done] {
            var policy = SleepWakePolicy()
            let pauses = policy.willSleep(phase: phase)
            #expect(!pauses)
            #expect(!policy.didWake())
        }
    }

    @Test func aMeetingResumedOrStoppedInTheMeantimeIsLeftAlone() {
        var resumedByPerson = SleepWakePolicy()
        _ = resumedByPerson.willSleep(phase: .recording)
        let resumesAgain = resumedByPerson.resumeIsDue(phase: .recording)
        #expect(!resumesAgain)
        #expect(!resumedByPerson.pausedForSleep)

        var stoppedByPerson = SleepWakePolicy()
        _ = stoppedByPerson.willSleep(phase: .recording)
        let resumesStopped = stoppedByPerson.resumeIsDue(phase: .summarizing)
        #expect(!resumesStopped)
    }

    @Test func aResumeHappensOnlyOnce() {
        var policy = SleepWakePolicy()
        _ = policy.willSleep(phase: .recording)
        let first = policy.resumeIsDue(phase: .paused)
        let second = policy.resumeIsDue(phase: .paused)
        #expect(first)
        #expect(!second)
    }

    @Test func theRecordingWaitsAMomentForTheAudioDevices() {
        #expect(SleepWakePolicy.resumeDelay == 2)
    }
}
