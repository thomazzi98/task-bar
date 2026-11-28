import Foundation
import Testing
@testable import TaskBarCore

@Suite("Pause and resume reconciliation")
struct PauseReconciliationTests {
    @Test func aRecordingThatShouldBePausedPauses() {
        #expect(PauseStep.next(wantsPaused: true, isRecording: true, isPaused: false) == .pause)
    }

    @Test func aPausedRecorderThatShouldRecordResumes() {
        #expect(PauseStep.next(wantsPaused: false, isRecording: false, isPaused: true) == .resume)
    }

    @Test func aRecorderWhereTheRequestWantsItHasNothingToDo() {
        #expect(PauseStep.next(wantsPaused: true, isRecording: false, isPaused: true) == nil)
        #expect(PauseStep.next(wantsPaused: false, isRecording: true, isPaused: false) == nil)
    }

    @Test func aRecorderThatIsNotLiveIsLeftAlone() {
        // Not started, stopping or stopped: neither flag is set.
        #expect(PauseStep.next(wantsPaused: true, isRecording: false, isPaused: false) == nil)
        #expect(PauseStep.next(wantsPaused: false, isRecording: false, isPaused: false) == nil)
    }

    @Test func theLatestRequestWinsWhenARequestArrivesDuringATransition() {
        // Pause was running, resume arrived meanwhile: after the pause the next step is a resume.
        var wantsPaused = true
        var isPaused = false
        var steps: [PauseStep] = []
        while let step = PauseStep.next(wantsPaused: wantsPaused, isRecording: !isPaused, isPaused: isPaused) {
            steps.append(step)
            isPaused = step == .pause
            if steps.count == 1 { wantsPaused = false }
        }
        #expect(steps == [.pause, .resume])
        #expect(!isPaused)
    }
}

@Suite("The interface follows the recorder")
struct FollowingRecorderTests {
    @Test func aPhaseThatDisagreesWithTheRecorderIsCorrected() {
        #expect(MeetingPhase.recording.following(recorderIsPaused: true, requestsInFlight: 0) == .paused)
        #expect(MeetingPhase.paused.following(recorderIsPaused: false, requestsInFlight: 0) == .recording)
    }

    @Test func aPhaseThatAgreesIsLeftAlone() {
        #expect(MeetingPhase.recording.following(recorderIsPaused: false, requestsInFlight: 0) == nil)
        #expect(MeetingPhase.paused.following(recorderIsPaused: true, requestsInFlight: 0) == nil)
    }

    @Test func aRequestInFlightExplainsTheDifference() {
        #expect(MeetingPhase.paused.following(recorderIsPaused: false, requestsInFlight: 1) == nil)
        #expect(MeetingPhase.recording.following(recorderIsPaused: true, requestsInFlight: 2) == nil)
    }

    @Test func onlyALiveMeetingFollowsTheRecorder() {
        for phase in [MeetingPhase.idle, .preparing, .summarizing, .done] {
            #expect(phase.following(recorderIsPaused: true, requestsInFlight: 0) == nil)
            #expect(phase.following(recorderIsPaused: false, requestsInFlight: 0) == nil)
        }
    }
}
