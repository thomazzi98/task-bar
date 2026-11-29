import Foundation
import Testing
@testable import TaskBarCore

/// The calls change the lifecycle, so each is made on its own line and its answer checked after:
/// a call inside `#expect` is made on a copy.
@Suite("Screen recording: phases")
struct ScreenRecordingLifecycleTests {
    /// A lifecycle that has started and is recording.
    private func recording() -> (lifecycle: RecordingLifecycle, attempt: Int) {
        var lifecycle = RecordingLifecycle()
        let attempt = lifecycle.begin() ?? 0
        _ = lifecycle.startSucceeded()
        return (lifecycle, attempt)
    }

    /// A lifecycle that is waiting for its start to finish.
    private func starting() -> (lifecycle: RecordingLifecycle, attempt: Int) {
        var lifecycle = RecordingLifecycle()
        let attempt = lifecycle.begin() ?? 0
        return (lifecycle, attempt)
    }

    // MARK: Starting

    @Test func aNewRecorderIsIdleAndStartingMovesItOn() {
        var lifecycle = RecordingLifecycle()
        #expect(lifecycle.phase == .idle)
        let attempt = lifecycle.begin()
        #expect(attempt != nil)
        #expect(lifecycle.phase == .starting)
        #expect(lifecycle.shouldContinueStart)
    }

    @Test func aRecorderRecordsOnceSoStartingTwiceIsRefused() {
        var lifecycle = RecordingLifecycle()
        _ = lifecycle.begin()
        let whileStarting = lifecycle.begin()
        _ = lifecycle.startSucceeded()
        let whileRecording = lifecycle.begin()
        #expect(whileStarting == nil)
        #expect(whileRecording == nil)
    }

    @Test func aStartThatSucceedsIsRecording() {
        var lifecycle = RecordingLifecycle()
        _ = lifecycle.begin()
        let outcome = lifecycle.startSucceeded()
        #expect(outcome == .recording)
        #expect(lifecycle.phase == .recording)
    }

    @Test func aStartThatFailedLeavesTheRecorderReadyToTryAgain() {
        var lifecycle = RecordingLifecycle()
        let first = lifecycle.begin()
        lifecycle.startDidNotSucceed()
        #expect(lifecycle.phase == .idle)
        let second = lifecycle.begin()
        #expect(first != nil)
        #expect(second != nil)
        #expect(second != first, "each attempt has a number of its own")
    }

    // MARK: Stop

    @Test func stoppingARecorderThatNeverStartedFinishesItWithNothingToMake() {
        var lifecycle = RecordingLifecycle()
        let action = lifecycle.requestStop()
        #expect(action == .nothingToFinish)
        #expect(lifecycle.phase == .finished)
        let restart = lifecycle.begin()
        #expect(restart == nil, "a stopped recorder does not start afterwards")
    }

    @Test func stoppingARecordingFinishesIt() {
        var (lifecycle, _) = recording()
        let action = lifecycle.requestStop()
        #expect(action == .finishRecording)
        #expect(lifecycle.phase == .finishing)
        lifecycle.finishCompleted()
        #expect(lifecycle.phase == .finished)
    }

    @Test func aSecondStopJoinsTheFirstWhateverPhaseItIsIn() {
        var (lifecycle, _) = recording()
        _ = lifecycle.requestStop()
        let whileFinishing = lifecycle.requestStop()
        lifecycle.finishCompleted()
        let afterwards = lifecycle.requestStop()
        #expect(whileFinishing == .joinFinishing)
        #expect(afterwards == .joinFinishing)
    }

    // MARK: Stop during a start

    @Test func aStopDuringAStartCancelsTheStartAndTheStartMustNotSucceed() {
        var (lifecycle, _) = starting()
        let action = lifecycle.requestStop()
        #expect(action == .cancelStart)
        #expect(!lifecycle.shouldContinueStart, "the start sees it at its next step")
        let outcome = lifecycle.startSucceeded()
        #expect(outcome == .cancelled, "a start never succeeds after a stop was asked for")
        #expect(lifecycle.phase == .starting, "the start still has to give back what it made")
    }

    @Test func aCancelledStartEndsWithTheRecorderFinishedWhetherItFailedOrNot() {
        var (lifecycle, _) = starting()
        _ = lifecycle.requestStop()
        lifecycle.startDidNotSucceed()
        #expect(lifecycle.phase == .finished, "the stop was asked for, so the recorder is not ready to try again")
        let restart = lifecycle.begin()
        #expect(restart == nil)
    }

    @Test func twoStopsDuringAStartShareTheOneThatCancels() {
        var (lifecycle, _) = starting()
        let first = lifecycle.requestStop()
        let second = lifecycle.requestStop()
        #expect(first == .cancelStart)
        #expect(second == .joinFinishing)
    }

    @Test func aStopThatGivesUpWaitingFinishesTheRecorderSoTheStartCannotGoOn() {
        var (lifecycle, _) = starting()
        _ = lifecycle.requestStop()
        let changed = lifecycle.abandonStart()
        #expect(changed)
        #expect(lifecycle.phase == .finished)
        #expect(!lifecycle.shouldContinueStart)
        // The start wakes up later, whatever it was waiting on, and finds the recorder finished.
        let outcome = lifecycle.startSucceeded()
        #expect(outcome == .cancelled)
        #expect(lifecycle.phase == .finished)
    }

    @Test func abandoningNeedsAStopToHaveBeenAsked() {
        var (lifecycle, _) = starting()
        let changed = lifecycle.abandonStart()
        #expect(!changed)
        #expect(lifecycle.phase == .starting)
    }

    // MARK: Ending by itself

    @Test func aCaptureThatEndsWhileRecordingStartsFinishing() {
        var (lifecycle, attempt) = recording()
        let first = lifecycle.requestEnd(.windowClosed, attempt: attempt)
        #expect(first)
        #expect(lifecycle.phase == .finishing)
        let second = lifecycle.requestEnd(.diskNearlyFull, attempt: attempt)
        #expect(!second, "only the first end counts")
    }

    @Test func aCaptureThatEndsAfterAStopIsNotASecondEnd() {
        var (lifecycle, attempt) = recording()
        _ = lifecycle.requestStop()
        let ended = lifecycle.requestEnd(.windowClosed, attempt: attempt)
        #expect(!ended)
    }

    @Test func anEndDuringTheStartWaitsForTheStartToFinish() {
        var (lifecycle, attempt) = starting()
        let finishNow = lifecycle.requestEnd(.windowClosed, attempt: attempt)
        #expect(!finishNow, "there is nothing to finish yet")
        let outcome = lifecycle.startSucceeded()
        #expect(outcome == .recordingThenEnd(.windowClosed))
        #expect(lifecycle.phase == .finishing)
    }

    @Test func anEndDuringAStartThatThenFailsIsForgotten() {
        var (lifecycle, attempt) = starting()
        _ = lifecycle.requestEnd(.windowClosed, attempt: attempt)
        lifecycle.startDidNotSucceed()
        let second = lifecycle.begin()
        let outcome = lifecycle.startSucceeded()
        #expect(outcome == .recording, "the earlier attempt's end does not carry over")
        #expect((second ?? 0) > attempt)
    }

    @Test func anEndAfterAStopDuringTheStartDoesNotReviveIt() {
        var (lifecycle, attempt) = starting()
        _ = lifecycle.requestStop()
        let ended = lifecycle.requestEnd(.windowClosed, attempt: attempt)
        #expect(!ended)
        let outcome = lifecycle.startSucceeded()
        #expect(outcome == .cancelled)
    }

    @Test func aLateCallbackOfAnEarlierAttemptEndsNothing() {
        var lifecycle = RecordingLifecycle()
        let first = lifecycle.begin() ?? 0
        lifecycle.startDidNotSucceed()
        let second = lifecycle.begin() ?? 0
        _ = lifecycle.startSucceeded()
        let stale = lifecycle.requestEnd(.displayDisconnected, attempt: first)
        #expect(!stale)
        #expect(lifecycle.phase == .recording)
        let current = lifecycle.requestEnd(.displayDisconnected, attempt: second)
        #expect(current)
    }

    @Test func anEndWhenNothingIsRunningIsIgnored() {
        var idle = RecordingLifecycle()
        let early = idle.requestEnd(.windowClosed, attempt: 0)
        #expect(!early)

        var (finished, attempt) = recording()
        _ = finished.requestStop()
        finished.finishCompleted()
        let late = finished.requestEnd(.windowClosed, attempt: attempt)
        #expect(!late)
    }

    // MARK: Who gets the result

    @Test func theResultGoesToWhoeverTakesItFirst() {
        var lifecycle = RecordingLifecycle()
        let first = lifecycle.claimResult()
        let second = lifecycle.claimResult()
        #expect(first)
        #expect(!second)
    }

    @Test func aStopThatTakesTheResultKeepsTheEndedHandlerFromGettingItToo() {
        // The recording ended by itself and is being finished; the owner calls stop() before the
        // handler has been given anything.
        var (lifecycle, attempt) = recording()
        _ = lifecycle.requestEnd(.windowClosed, attempt: attempt)
        let action = lifecycle.requestStop()
        let stopTookIt = lifecycle.claimResult()
        let handlerGotIt = lifecycle.claimResult()
        #expect(action == .joinFinishing)
        #expect(stopTookIt)
        #expect(!handlerGotIt)
    }

    @Test func aHandlerThatTookTheResultFirstLeavesAnyLaterStopThePlainJoin() {
        var (lifecycle, attempt) = recording()
        _ = lifecycle.requestEnd(.windowClosed, attempt: attempt)
        let handlerGotIt = lifecycle.claimResult()
        lifecycle.finishCompleted()
        // A later stop() is still answered with what was finished: it joins, and starts nothing new.
        let action = lifecycle.requestStop()
        #expect(handlerGotIt)
        #expect(action == .joinFinishing)
    }
}
