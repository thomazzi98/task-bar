import Foundation
import Testing
@testable import TaskBarCore

@Suite("Meeting phase")
struct MeetingPhaseTests {
    private func run(_ events: [MeetingPhase.Event], from start: MeetingPhase = .idle) -> (phase: MeetingPhase, effects: [MeetingPhase.Effect]) {
        var phase = start
        var effects: [MeetingPhase.Effect] = []
        for event in events { effects += phase.handle(event) }
        return (phase, effects)
    }

    @Test func aMeetingWalksFromIdleToDone() {
        let result = run([
            .startRequested, .prepared, .pauseToggled, .pauseToggled,
            .stopRequested(.keep(hasTranscript: true), summarize: true), .summaryFinished, .dismissed
        ])
        #expect(result.phase == .idle)
        #expect(result.effects == [.beginPreparation, .pauseRecorder, .resumeRecorder, .finish(summarize: true)])
    }

    @Test func stoppingWithoutASummaryIsDoneAtOnce() {
        let result = run([.startRequested, .prepared, .stopRequested(.keep(hasTranscript: true), summarize: false)])
        #expect(result.phase == .done)
        #expect(result.effects.last == .finish(summarize: false))
    }

    @Test func aRecordingWithNothingWorthKeepingIsDiscarded() {
        for start in [MeetingPhase.recording, .paused] {
            let result = run([.stopRequested(.discard, summarize: true)], from: start)
            #expect(result.phase == .idle)
            #expect(result.effects == [.discard])
        }
    }

    @Test func aKeptRecordingWithoutATranscriptIsSavedWithoutASummary() {
        for start in [MeetingPhase.recording, .paused] {
            let result = run([.stopRequested(.keep(hasTranscript: false), summarize: true)], from: start)
            #expect(result.phase == .done)
            #expect(result.effects == [.finish(summarize: false)])
        }
    }

    @Test func aFailedSummaryStillEndsInDoneAndSaysSo() {
        let result = run([.summaryFailed], from: .summarizing)
        #expect(result.phase == .done)
        #expect(result.effects == [.reportSummaryFailure])
    }

    @Test func aFailedPreparationGoesBackToIdle() {
        let result = run([.startRequested, .preparationFailed])
        #expect(result.phase == .idle)
        #expect(result.effects == [.beginPreparation, .reportPreparationFailure])
    }

    @Test func eventsThatMakeNoSenseChangeNothing() {
        // A second Start (a double click, a key held down) must not start a second meeting.
        for phase in [MeetingPhase.preparing, .recording, .paused, .summarizing] {
            let result = run([.startRequested], from: phase)
            #expect(result.phase == phase)
            #expect(result.effects.isEmpty)
        }
        #expect(run([.stopRequested(.keep(hasTranscript: true), summarize: true)], from: .idle).effects.isEmpty)
        #expect(run([.pauseToggled], from: .idle).phase == .idle)
        #expect(run([.pauseToggled], from: .summarizing).phase == .summarizing)
        #expect(run([.dismissed], from: .recording).phase == .recording)
        #expect(run([.summaryFinished], from: .recording).phase == .recording)
        // Stopping while capture is still being set up is ignored: there is nothing to stop yet.
        #expect(run([.stopRequested(.keep(hasTranscript: true), summarize: true)], from: .preparing).phase == .preparing)
    }

    @Test func aNewMeetingCanStartFromTheDoneCard() {
        let result = run([.startRequested], from: .done)
        #expect(result.phase == .preparing)
        #expect(result.effects == [.beginPreparation])
    }

    @Test func actionKeysAreRegisteredOnlyWhileRecordingOrPaused() {
        let registered = Set([MeetingPhase.idle, .preparing, .recording, .paused, .summarizing, .done].filter(\.registersActionHotKeys))
        #expect(registered == [.recording, .paused])
        #expect(MeetingPhase.recording.isLive)
        #expect(MeetingPhase.paused.isLive)
        #expect(!MeetingPhase.summarizing.isLive)
    }

    @Test func aMeetingCanStartOnlyWhenNothingIsInProgress() {
        let startable = Set([MeetingPhase.idle, .preparing, .recording, .paused, .summarizing, .done].filter(\.canStart))
        #expect(startable == [.idle, .done])
    }

    @Test func theMenuBarSymbolFollowsThePhase() {
        #expect(MeetingPhase.recording.statusSymbol == "waveform")
        #expect(MeetingPhase.paused.statusSymbol == "waveform.slash")
        for phase in [MeetingPhase.idle, .preparing, .summarizing, .done] {
            #expect(phase.statusSymbol == "checklist")
        }
    }
}

@Suite("Question cue")
struct QuestionCueTests {
    @Test func aLineEndingInAQuestionMarkWithThreeWordsIsAQuestion() {
        #expect(QuestionCue.isQuestion("And what happens if the client retries after a day?"))
        #expect(QuestionCue.isQuestion("  Can you share it?  "))
        #expect(QuestionCue.isQuestion("E se o cliente tentar de novo depois de um dia?"))
    }

    @Test func quotesAfterTheQuestionMarkAreIgnored() {
        #expect(QuestionCue.isQuestion("She asked \"are you ready?\""))
        #expect(QuestionCue.isQuestion("He said \u{201C}is it done yet?\u{201D}"))
    }

    @Test func shortOrUnpunctuatedLinesAreNot() {
        #expect(!QuestionCue.isQuestion("Really?"))
        #expect(!QuestionCue.isQuestion("Sure, ok?"))
        #expect(!QuestionCue.isQuestion("What happens next"))
        #expect(!QuestionCue.isQuestion("I wonder what happens next."))
        #expect(!QuestionCue.isQuestion("Is it ready? Yes it is."))
        #expect(!QuestionCue.isQuestion(""))
        #expect(!QuestionCue.isQuestion("?"))
    }
}

@Suite("Share exposure")
struct ShareExposureTests {
    @Test func withTwoDisplaysItNamesTheOneThePanelIsOn() {
        let exposure = ShareExposure(displayCount: 2, isMirrored: false, displayName: "Built-in Display")
        #expect(exposure.text == "On Built-in Display")
        #expect(exposure.tone == .neutral)
        #expect(exposure.tooltip(hideShortcut: "⌃⌥M") == "Sharing another display or a single window does not show this panel. Sharing this display does.")
        #expect(ShareExposure(displayCount: 3, isMirrored: false, displayName: "LG UltraFine").text == "On LG UltraFine")
    }

    @Test func withOneDisplayItWarnsAboutSharingTheWholeScreen() {
        let exposure = ShareExposure(displayCount: 1, isMirrored: false, displayName: "Built-in Display")
        #expect(exposure.text == "Visible if you share your whole screen")
        #expect(exposure.tone == .amber)
        #expect(exposure.tooltip(hideShortcut: "⌃⌥M") == "Share a window or a tab instead of the entire screen, or hide the panel with ⌃⌥M.")
    }

    @Test func theHideAdviceNamesTheShortcutThePersonHas() {
        let exposure = ShareExposure(displayCount: 1, isMirrored: false, displayName: "Built-in Display")
        #expect(exposure.tooltip(hideShortcut: "⌘⇧P") == "Share a window or a tab instead of the entire screen, or hide the panel with ⌘⇧P.")
    }

    @Test func withNoShortcutTheHideAdviceNamesNoKey() {
        let exposure = ShareExposure(displayCount: 1, isMirrored: false, displayName: "Built-in Display")
        for none in [nil, "", "  "] {
            let tooltip = exposure.tooltip(hideShortcut: none)
            #expect(tooltip == "Share a window or a tab instead of the entire screen, or hide the panel.")
            #expect(!tooltip.contains("⌃"))
        }
    }

    @Test func adviceThatDoesNotMentionHidingIgnoresTheShortcut() {
        let two = ShareExposure(displayCount: 2, isMirrored: false, displayName: "A")
        #expect(two.tooltip(hideShortcut: "⌃⌥M") == two.tooltip(hideShortcut: nil))
        let mirrored = ShareExposure(displayCount: 2, isMirrored: true, displayName: "A")
        #expect(mirrored.tooltip(hideShortcut: "⌃⌥M") == mirrored.tooltip(hideShortcut: nil))
    }

    @Test func mirroringWinsOverTheDisplayCount() {
        for count in [1, 2, 3] {
            let exposure = ShareExposure(displayCount: count, isMirrored: true, displayName: "Built-in Display")
            #expect(exposure.text == "Displays are mirrored")
            #expect(exposure.tone == .amber)
            #expect(exposure.tooltip(hideShortcut: "⌃⌥M") == "The panel appears on every mirrored display.")
        }
    }

    @Test func noWordingClaimsThePanelIsHidden() {
        let all = [
            ShareExposure(displayCount: 1, isMirrored: false, displayName: "A"),
            ShareExposure(displayCount: 2, isMirrored: false, displayName: "A"),
            ShareExposure(displayCount: 2, isMirrored: true, displayName: "A")
        ].flatMap { [$0.text, $0.tooltip(hideShortcut: "⌃⌥M")] }
        for text in all {
            for forbidden in ["invisible", "private", "hidden"] {
                #expect(!text.lowercased().contains(forbidden))
            }
        }
    }

    @Test func aBlankDisplayNameStillReads() {
        #expect(ShareExposure(displayCount: 2, isMirrored: false, displayName: "  ").text == "On this display")
    }
}

@Suite("Panel hints")
struct PanelHintTests {
    @Test func theHideHintNamesTheShortcutThePersonHas() {
        #expect(PanelHint.hide(shortcut: "⌃⌥M") == "Hide (⌃⌥M). Recording continues.")
        #expect(PanelHint.hide(shortcut: "⌘⇧H") == "Hide (⌘⇧H). Recording continues.")
    }

    @Test func aClearedShortcutLeavesTheHintOut() {
        for none in [nil, "", "   "] {
            #expect(PanelHint.hide(shortcut: none) == "Hide. Recording continues.")
        }
    }
}

@Suite("Recording timer")
struct RecordingTimerTests {
    private let start = referenceDate

    @Test func countsFromTheStart() {
        let timer = RecordingTimer(startedAt: start)
        #expect(timer.elapsed(at: start.addingTimeInterval(767)) == 767)
        #expect(timer.text(at: start.addingTimeInterval(767)) == "12:47")
        #expect(timer.text(at: start.addingTimeInterval(3_723)) == "1:02:03")
        #expect(timer.elapsed(at: start.addingTimeInterval(-5)) == 0)
    }

    @Test func aPauseFreezesItAndDoesNotCount() {
        var timer = RecordingTimer(startedAt: start)
        timer.pause(at: start.addingTimeInterval(60))
        #expect(timer.isPaused)
        #expect(timer.elapsed(at: start.addingTimeInterval(500)) == 60)

        timer.resume(at: start.addingTimeInterval(360))
        #expect(!timer.isPaused)
        #expect(timer.elapsed(at: start.addingTimeInterval(400)) == 100)
    }

    @Test func pausingTwiceOrResumingWithoutAPauseChangesNothing() {
        var timer = RecordingTimer(startedAt: start)
        timer.resume(at: start.addingTimeInterval(10))
        timer.pause(at: start.addingTimeInterval(20))
        timer.pause(at: start.addingTimeInterval(50))
        #expect(timer.elapsed(at: start.addingTimeInterval(90)) == 20)
    }
}
