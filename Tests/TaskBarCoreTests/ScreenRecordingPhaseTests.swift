import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: what each key press does")
struct ScreenRecordingPhaseTests {
    private func phase(after events: [ScreenRecordingPhase.Event], from start: ScreenRecordingPhase = .idle) -> ScreenRecordingPhase {
        var phase = start
        for event in events { _ = phase.handle(event) }
        return phase
    }

    @Test func theShortcutOpensThePickerWhenNothingIsRecording() {
        var phase = ScreenRecordingPhase.idle
        #expect(phase.handle(.toggleRequested) == [.showPicker])
        #expect(phase == .choosing)
    }

    @Test func theShortcutAgainWhileThePickerIsOpenClosesIt() {
        var phase = ScreenRecordingPhase.choosing
        #expect(phase.handle(.toggleRequested) == [.closePicker])
        #expect(phase == .idle)
    }

    @Test func theShortcutStopsARecordingThatRuns() {
        var phase = ScreenRecordingPhase.recording
        #expect(phase.handle(.toggleRequested) == [.beginStopping])
        #expect(phase == .finishing)
    }

    @Test func aStopButtonStopsItToo() {
        var phase = ScreenRecordingPhase.recording
        #expect(phase.handle(.stopRequested) == [.beginStopping])
        #expect(phase == .finishing)
    }

    @Test func aPressWhileTheRecorderStartsOrFinishesDoesNothing() {
        for busy in [ScreenRecordingPhase.starting, .finishing] {
            var phase = busy
            #expect(phase.handle(.toggleRequested).isEmpty)
            #expect(phase == busy)
        }
    }

    @Test func aStopWithNothingToStopDoesNothing() {
        for waiting in [ScreenRecordingPhase.idle, .choosing, .starting, .finishing] {
            var phase = waiting
            #expect(phase.handle(.stopRequested).isEmpty)
            #expect(phase == waiting)
        }
    }

    @Test func aRecordingMadeStartToFinishVisitsEveryPhaseInOrder() {
        var phase = ScreenRecordingPhase.idle
        var seen = [phase]
        for event in [ScreenRecordingPhase.Event.toggleRequested, .pickerChose, .startSucceeded, .toggleRequested, .finished] {
            _ = phase.handle(event)
            seen.append(phase)
        }
        #expect(seen == [.idle, .choosing, .starting, .recording, .finishing, .idle])
    }

    @Test func cancellingThePickerOrFailingToStartGoesBackToIdle() {
        #expect(phase(after: [.pickerCancelled], from: .choosing) == .idle)
        #expect(phase(after: [.startFailed], from: .starting) == .idle)
    }

    @Test func aRecordingThatEndsByItselfIsOverWhateverItWasDoing() {
        for running in [ScreenRecordingPhase.starting, .recording, .finishing] {
            #expect(phase(after: [.endedByItself], from: running) == .idle)
        }
    }

    @Test func aResultThatArrivesTwiceChangesNothingTheSecondTime() {
        // The recorder's callback and the stop that raced with it both report the end.
        var phase = ScreenRecordingPhase.finishing
        _ = phase.handle(.finished)
        #expect(phase == .idle)
        #expect(phase.handle(.finished).isEmpty)
        #expect(phase.handle(.endedByItself).isEmpty)
        #expect(phase == .idle)
    }

    @Test func aSecondRecordingCannotStartWhileOneIsBeingChosenStartedMadeOrFinished() {
        #expect(!ScreenRecordingPhase.idle.isBusy)
        for busy in [ScreenRecordingPhase.choosing, .starting, .recording, .finishing] {
            #expect(busy.isBusy)
        }
    }

    @Test func theStopIconExistsOnlyFromCaptureUntilTheFileIsFinal() {
        #expect(ScreenRecordingPhase.recording.showsStopControl)
        #expect(ScreenRecordingPhase.finishing.showsStopControl)
        for hidden in [ScreenRecordingPhase.idle, .choosing, .starting] {
            #expect(!hidden.showsStopControl)
        }
    }

    @Test func whileTheFileIsFinishedTheIconIsDisabledAndLooksDifferent() {
        #expect(ScreenRecordingPhase.recording.stopControlIsEnabled)
        #expect(!ScreenRecordingPhase.finishing.stopControlIsEnabled)
        #expect(ScreenRecordingPhase.recording.stopSymbol != ScreenRecordingPhase.finishing.stopSymbol)
    }

    @Test func quittingHasAFileToKeepFromTheStartUntilItIsFinal() {
        #expect(!ScreenRecordingPhase.idle.holdsAFile)
        #expect(!ScreenRecordingPhase.choosing.holdsAFile)
        for holding in [ScreenRecordingPhase.starting, .recording, .finishing] {
            #expect(holding.holdsAFile)
        }
    }

    @Test func theMenuOffersStartWhenIdleAndStopWithTheElapsedTimeWhileRecording() {
        let idle = ScreenRecordingLabels.menuItem(for: .idle, elapsed: 0)
        #expect(idle.isEnabled)
        let recording = ScreenRecordingLabels.menuItem(for: .recording, elapsed: 134)
        #expect(recording.isEnabled)
        #expect(recording.title.contains("2:14"))
        for waiting in [ScreenRecordingPhase.choosing, .starting, .finishing] {
            #expect(!ScreenRecordingLabels.menuItem(for: waiting, elapsed: 0).isEnabled)
        }
    }
}
