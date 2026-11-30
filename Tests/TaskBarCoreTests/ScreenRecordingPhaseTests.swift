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

    @Test func aPressWhileTheFileIsBeingFinishedDoesNothing() {
        var phase = ScreenRecordingPhase.finishing
        #expect(phase.handle(.toggleRequested).isEmpty)
        #expect(phase == .finishing)
    }

    @Test func aStopWithNothingToStopDoesNothing() {
        for waiting in [ScreenRecordingPhase.idle, .choosing, .finishing] {
            var phase = waiting
            #expect(phase.handle(.stopRequested).isEmpty)
            #expect(phase == waiting)
        }
    }

    @Test func aStartCanBeGivenUpWithTheShortcutTheMenuOrTheCard() {
        // The recorder supports it (its start then throws `.cancelled`), and a start can wait on a
        // permission prompt for as long as the person does.
        for event in [ScreenRecordingPhase.Event.toggleRequested, .stopRequested] {
            var phase = ScreenRecordingPhase.starting
            #expect(phase.handle(event) == [.beginStopping])
            // It stays a start until the recorder has answered, so nothing else can begin meanwhile.
            #expect(phase == .starting)
            #expect(phase.isBusy)
        }
    }

    @Test func aStartGivenUpIsOverOnceTheRecorderSaysNothingWasRecorded() {
        #expect(phase(after: [.toggleRequested, .startFailed], from: .starting) == .idle)
        #expect(phase(after: [.stopRequested, .finished], from: .starting) == .idle)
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
        for waiting in [ScreenRecordingPhase.choosing, .finishing] {
            #expect(!ScreenRecordingLabels.menuItem(for: waiting, elapsed: 0).isEnabled)
        }
    }

    @Test func whileTheRecorderStartsTheMenuAndThePanelOfferToCancel() {
        let menu = ScreenRecordingLabels.menuItem(for: .starting, elapsed: 0)
        #expect(menu.isEnabled)
        #expect(menu.title == ScreenRecordingLabels.cancelMenuItem)
        let panel = ScreenRecordingLabels.panelItem(for: .starting)
        #expect(panel.isEnabled)
        #expect(panel.title == ScreenRecordingLabels.cancelMenuItem)
    }

    @Test func thePanelOffersStartStopOrNothingAccordingToThePhase() {
        #expect(ScreenRecordingLabels.panelItem(for: .idle) == (ScreenRecordingLabels.startPanelItem, true))
        #expect(ScreenRecordingLabels.panelItem(for: .recording) == (ScreenRecordingLabels.stopPanelItem, true))
        for waiting in [ScreenRecordingPhase.choosing, .finishing] {
            #expect(!ScreenRecordingLabels.panelItem(for: waiting).isEnabled)
        }
    }

    @Test func aMenuBarWithNoRoomForTheStopIconPutsAMarkOnTaskBarsOwn() {
        for running in [ScreenRecordingPhase.recording, .finishing] {
            #expect(running.needsMarkOnMainIcon(stopIconIsVisible: false))
            #expect(!running.needsMarkOnMainIcon(stopIconIsVisible: true))
        }
        // With no recording there is nothing to mark, whatever became of an icon that is gone.
        for quiet in [ScreenRecordingPhase.idle, .choosing, .starting] {
            #expect(!quiet.needsMarkOnMainIcon(stopIconIsVisible: false))
        }
    }

}
