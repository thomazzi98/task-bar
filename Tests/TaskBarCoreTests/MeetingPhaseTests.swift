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

    private let summarisable = RecordingVerdict.keep(hasTranscript: true, isShort: false)

    @Test func aMeetingWalksFromIdleToDone() {
        let result = run([
            .startRequested, .prepared, .pauseToggled, .pauseToggled,
            .stopRequested(summarisable, summarize: true), .dismissed
        ])
        #expect(result.phase == .idle)
        #expect(result.effects == [.beginPreparation, .pauseRecorder, .resumeRecorder, .finish(summarize: true)])
    }

    @Test func stoppingIsDoneAtOnceWhateverBecomesOfTheSummary() {
        // The summary is a job on the saved meeting, so Stop never waits for it.
        let withSummary = run([.startRequested, .prepared, .stopRequested(summarisable, summarize: true)])
        #expect(withSummary.phase == .done)
        #expect(withSummary.effects.last == .finish(summarize: true))

        let without = run([.startRequested, .prepared, .stopRequested(summarisable, summarize: false)])
        #expect(without.phase == .done)
        #expect(without.effects.last == .finish(summarize: false))
    }

    @Test func aShortKeptRecordingIsSavedWithoutASummary() {
        let short = RecordingVerdict.keep(hasTranscript: true, isShort: true)
        let result = run([.stopRequested(short, summarize: true)], from: .recording)
        #expect(result.phase == .done)
        #expect(result.effects == [.finish(summarize: false)])
    }

    @Test func aNewMeetingStartsFromDoneAndTheDoneCardAlwaysCloses() {
        #expect(run([.startRequested], from: .done).phase == .preparing)
        #expect(run([.dismissed], from: .done).phase == .idle)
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
            let result = run([.stopRequested(.keep(hasTranscript: false, isShort: false), summarize: true)], from: start)
            #expect(result.phase == .done)
            #expect(result.effects == [.finish(summarize: false)])
        }
    }

    @Test func aFailedPreparationGoesBackToIdle() {
        let result = run([.startRequested, .preparationFailed])
        #expect(result.phase == .idle)
        #expect(result.effects == [.beginPreparation, .reportPreparationFailure])
    }

    @Test func eventsThatMakeNoSenseChangeNothing() {
        // A second Start (a double click, a key held down) must not start a second meeting.
        for phase in [MeetingPhase.preparing, .recording, .paused] {
            let result = run([.startRequested], from: phase)
            #expect(result.phase == phase)
            #expect(result.effects.isEmpty)
        }
        #expect(run([.stopRequested(summarisable, summarize: true)], from: .idle).effects.isEmpty)
        #expect(run([.pauseToggled], from: .idle).phase == .idle)
        #expect(run([.pauseToggled], from: .done).phase == .done)
        #expect(run([.dismissed], from: .recording).phase == .recording)
        // Stopping while capture is still being set up is ignored: there is nothing to stop yet.
        #expect(run([.stopRequested(summarisable, summarize: true)], from: .preparing).phase == .preparing)
        // A meeting that is already saved cannot be stopped again.
        #expect(run([.stopRequested(summarisable, summarize: true)], from: .done).effects.isEmpty)
    }

    @Test func aNewMeetingCanStartFromTheDoneCard() {
        let result = run([.startRequested], from: .done)
        #expect(result.phase == .preparing)
        #expect(result.effects == [.beginPreparation])
    }

    @Test func actionKeysAreRegisteredOnlyWhileRecordingOrPaused() {
        let registered = Set([MeetingPhase.idle, .preparing, .recording, .paused, .done].filter(\.registersActionHotKeys))
        #expect(registered == [.recording, .paused])
        #expect(MeetingPhase.recording.isLive)
        #expect(MeetingPhase.paused.isLive)
        #expect(!MeetingPhase.done.isLive)
    }

    @Test func aMeetingCanStartOnlyWhenNothingIsInProgress() {
        let startable = Set([MeetingPhase.idle, .preparing, .recording, .paused, .done].filter(\.canStart))
        #expect(startable == [.idle, .done])
    }

    @Test func onlyTheDoneCardIsClosedByHidingThePanel() {
        // Hiding the panel (the shortcut, Escape) closes a Done card, so the shortcut that follows
        // opens the Ready card. A Ready card, a recording being set up or a live one is only hidden.
        let closed = Set([MeetingPhase.idle, .preparing, .recording, .paused, .done].filter(\.isClosedByHidingThePanel))
        #expect(closed == [.done])
        // And what closing it leads to is a phase a new meeting can start from.
        var phase = MeetingPhase.done
        _ = phase.handle(.dismissed)
        #expect(phase == .idle)
        #expect(phase.canStart)
    }

    @Test func theMenuBarSymbolFollowsThePhase() {
        #expect(MeetingPhase.recording.statusSymbol == "waveform")
        #expect(MeetingPhase.paused.statusSymbol == "waveform.slash")
        for phase in [MeetingPhase.idle, .preparing, .done] {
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
        #expect(exposure.tooltip(hideShortcut: "⌃⌥M") == "Sharing another display or a single window does not show this panel. Sharing this display can.")
        #expect(ShareExposure(displayCount: 3, isMirrored: false, displayName: "LG UltraFine").text == "On LG UltraFine")
    }

    @Test func withOneDisplayItWarnsAboutSharingTheWholeScreen() {
        let exposure = ShareExposure(displayCount: 1, isMirrored: false, displayName: "Built-in Display")
        #expect(exposure.text == "Can be visible if you share your whole screen")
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
