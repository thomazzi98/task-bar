import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: the countdown")
struct ScreenRecordingCountdownTests {
    // MARK: The setting

    @Test func itIsOffUnlessTheStoredValueIsOneOfTheLengthsOffered() {
        #expect(RecordingCountdown(stored: 0) == .off)
        #expect(RecordingCountdown(stored: 3) == .threeSeconds)
        #expect(RecordingCountdown(stored: 5) == .fiveSeconds)
        for odd in [-1, 1, 2, 4, 10, 600, Int.max] {
            #expect(RecordingCountdown(stored: odd) == .off)
        }
    }

    @Test func theNumbersCountDownFromTheLengthToOne() {
        #expect(RecordingCountdown.off.steps.isEmpty)
        #expect(RecordingCountdown.threeSeconds.steps == [3, 2, 1])
        #expect(RecordingCountdown.fiveSeconds.steps == [5, 4, 3, 2, 1])
        #expect(!RecordingCountdown.off.isOn)
        #expect(RecordingCountdown.threeSeconds.isOn)
    }

    @Test func everyLengthHasALabelAndTheWordsSayWhatHappens() {
        #expect(RecordingCountdown.allCases.map(\.label) == ["Off", "3 s", "5 s"])
        #expect(RecordingCountdown.settingsCaption.contains("Esc"))
        #expect(RecordingCountdown.title(remaining: 3) == "Recording starts in 3")
        #expect(RecordingCountdown.accessibilityLabel(remaining: 2).contains("2"))
    }

    @Test func theWindowServerGetsAMomentToLetGoOfTheNumberBeforeTheRecorderStarts() {
        #expect(RecordingCountdown.settleSeconds > 0.05)
        #expect(RecordingCountdown.settleSeconds < 0.5)
    }

    // MARK: Where it counts

    private let built = CaptureDisplay(id: 1, name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
    private let external = CaptureDisplay(id: 2, name: "Studio", frame: CGRect(x: 1512, y: -300, width: 2560, height: 1440), scale: 2)

    @Test func aDisplayOrARegionCountsOnItsOwnDisplay() {
        let displays = [built, external]
        #expect(RecordingCountdown.display(for: .display(id: 2), windowFrame: nil, in: displays)?.id == 2)
        #expect(RecordingCountdown.display(
            for: .region(displayID: 2, rect: CGRect(x: 10, y: 10, width: 100, height: 100)), windowFrame: nil, in: displays
        )?.id == 2)
    }

    @Test func aDisplayThatIsGoneFallsBackToTheFirstOneInsteadOfNowhere() {
        #expect(RecordingCountdown.display(for: .display(id: 99), windowFrame: nil, in: [built, external])?.id == 1)
        #expect(RecordingCountdown.display(for: .display(id: 1), windowFrame: nil, in: []) == nil)
    }

    @Test func aWindowCountsOnTheDisplayThatHoldsMostOfIt() {
        let displays = [built, external]
        let mostlyOnTheExternal = CGRect(x: 1400, y: 100, width: 800, height: 600)
        #expect(RecordingCountdown.display(for: .window(id: 5), windowFrame: mostlyOnTheExternal, in: displays)?.id == 2)
        let mostlyOnTheBuiltIn = CGRect(x: 1000, y: 100, width: 800, height: 600)
        #expect(RecordingCountdown.display(for: .window(id: 5), windowFrame: mostlyOnTheBuiltIn, in: displays)?.id == 1)
    }

    @Test func aWindowOffEveryDisplayCountsOnTheNearestOneAndOneWithNoFrameOnTheFirst() {
        let displays = [built, external]
        let away = CGRect(x: 4600, y: 100, width: 400, height: 300)
        #expect(RecordingCountdown.display(for: .window(id: 5), windowFrame: away, in: displays)?.id == 2)
        #expect(RecordingCountdown.display(for: .window(id: 5), windowFrame: nil, in: displays)?.id == 1)
        #expect(RecordingCountdown.display(for: .window(id: 5), windowFrame: .zero, in: displays)?.id == 1)
    }

    // MARK: The phase

    @Test func aChoiceWithACountdownCountsBeforeItStarts() {
        var phase = ScreenRecordingPhase.choosing
        #expect(phase.handle(.pickerChoseWithCountdown).isEmpty)
        #expect(phase == .countingDown)
        #expect(phase.handle(.countdownFinished).isEmpty)
        #expect(phase == .starting)
    }

    @Test func aCountdownIsGivenUpByTheShortcutTheMenuTheCardAndEscAndNothingIsLeft() {
        for event in [ScreenRecordingPhase.Event.toggleRequested, .stopRequested] {
            var phase = ScreenRecordingPhase.countingDown
            #expect(phase.handle(event) == [.cancelCountdown])
            #expect(phase == .idle)
        }
    }

    @Test func aCountdownIsBusyButHasNoFileNoStopIconAndNothingToPause() {
        let phase = ScreenRecordingPhase.countingDown
        #expect(phase.isBusy)
        #expect(phase.isWaitingToStart)
        #expect(!phase.holdsAFile)
        #expect(!phase.showsStopControl)
        #expect(!phase.needsMarkOnMainIcon(stopIconIsVisible: false))
        #expect(!phase.canPause && !phase.canResume)
    }

    @Test func aPauseOrAnEndEventDuringACountdownChangesNothing() {
        for event in [ScreenRecordingPhase.Event.pauseRequested, .resumeRequested, .startSucceeded, .endedByItself, .finished, .pickerChose] {
            var phase = ScreenRecordingPhase.countingDown
            #expect(phase.handle(event).isEmpty)
            #expect(phase == .countingDown)
        }
    }

    @Test func aCountdownThatEndsAfterItWasGivenUpDoesNotStartAnything() {
        var phase = ScreenRecordingPhase.countingDown
        _ = phase.handle(.stopRequested)
        #expect(phase.handle(.countdownFinished).isEmpty)
        #expect(phase == .idle)
    }

    @Test func theMenuAndThePanelOfferToCancelWhileItCounts() {
        let menu = ScreenRecordingLabels.menuItem(for: .countingDown, elapsed: 0)
        #expect(menu.isEnabled && menu.title == ScreenRecordingLabels.cancelMenuItem)
        let panel = ScreenRecordingLabels.panelItem(for: .countingDown)
        #expect(panel.isEnabled && panel.title == ScreenRecordingLabels.cancelMenuItem)
        #expect(ScreenRecordingLabels.pauseMenuItem(for: .countingDown) == nil)
        #expect(ScreenRecordingLabels.iconMenu(for: .countingDown, elapsed: 0).isEmpty)
    }

    @Test func aRecordingWithACountdownVisitsEveryPhaseInOrder() {
        var phase = ScreenRecordingPhase.idle
        var seen = [phase]
        let events: [ScreenRecordingPhase.Event] = [
            .toggleRequested, .pickerChoseWithCountdown, .countdownFinished, .startSucceeded, .toggleRequested, .finished
        ]
        for event in events {
            _ = phase.handle(event)
            seen.append(phase)
        }
        #expect(seen == [.idle, .choosing, .countingDown, .starting, .recording, .finishing, .idle])
    }
}
