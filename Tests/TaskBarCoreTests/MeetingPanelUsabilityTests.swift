import Foundation
import Testing
@testable import TaskBarCore

@Suite("Compact panel sizes")
struct CompactPanelSizeTests {
    private let display = DisplayInfo(
        id: "BUILTIN", name: "Built-in Display",
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875),
        isBuiltIn: true
    )

    @Test func theStripIsTwoRowsOnceThereIsAnAnswerAndOneBefore() {
        #expect(PanelPlacement.compactHeight(hasAnswer: true, isAsking: false) == 104)
        #expect(PanelPlacement.compactHeight(hasAnswer: false, isAsking: false) == 58)
    }

    @Test func theQuestionFieldAndANoticeEachAddAFixedHeight() {
        let base = PanelPlacement.compactHeight(hasAnswer: true, isAsking: false)
        #expect(PanelPlacement.compactHeight(hasAnswer: true, isAsking: true) == base + PanelPlacement.compactAskHeight)
        #expect(PanelPlacement.compactHeight(hasAnswer: true, isAsking: false, hasNotice: true) == base + PanelPlacement.compactNoticeHeight)
        #expect(PanelPlacement.compactHeight(hasAnswer: false, isAsking: true, hasNotice: true) == 58 + PanelPlacement.compactAskHeight + PanelPlacement.compactNoticeHeight)
    }

    @Test func aLargeTextSizeGivesTheAnswerThreeLinesOfItsOwn() {
        let large = PanelPlacement.compactHeight(hasAnswer: true, isAsking: false, bodyPointSize: 17)
        #expect(large > 104)
        #expect(large >= 44 + 3 * 17 * 1.2)
        #expect(PanelPlacement.compactHeight(hasAnswer: true, isAsking: false, bodyPointSize: 13) == 104)
    }

    @Test func theFrameTakesItsHeightFromWhatTheStripShows() throws {
        var layout = PanelLayout(anchor: PanelAnchor(displayID: "BUILTIN", x: 0.5, y: 0.01), isCompact: true)
        let empty = try #require(PanelPlacement.frame(for: layout, displays: [display], compactHeight: 58))
        let answered = try #require(PanelPlacement.frame(for: layout, displays: [display], compactHeight: 104))
        // It grows downward from the same top edge.
        #expect(empty.maxY == answered.maxY)
        #expect(answered.height == 104)
        layout.isCompact = false
        #expect(try #require(PanelPlacement.frame(for: layout, displays: [display], compactHeight: 58)).height == PanelPlacement.defaultSize.height)
    }

    @Test func theCompactStripIsWiderThanTheFullPanelAndHasItsOwnMinimum() throws {
        let layout = try #require(PanelPlacement.defaultLayout(displays: [display]))
        #expect(layout.isCompact)
        let strip = try #require(PanelPlacement.frame(for: layout, displays: [display]))
        #expect(strip.width == PanelPlacement.compactDefaultWidth)

        var narrow = layout
        narrow.compactWidth = 300
        #expect(try #require(PanelPlacement.frame(for: narrow, displays: [display])).width == PanelPlacement.compactMinimumWidth)
        narrow.isCompact = false
        narrow.width = 300
        #expect(try #require(PanelPlacement.frame(for: narrow, displays: [display])).width == PanelPlacement.minimumSize.width)
    }

    @Test func eachModeRemembersItsOwnWidth() throws {
        let compactFrame = CGRect(x: 400, y: 700, width: 600, height: 104)
        let fromCompact = try #require(PanelPlacement.layout(
            for: compactFrame, isCompact: true, expandedHeight: 480,
            previous: PanelLayout(anchor: PanelAnchor(displayID: "BUILTIN", x: 0.5, y: 0), isCompact: false, width: 430),
            displays: [display]
        ))
        #expect(fromCompact.compactWidth == 600)
        #expect(fromCompact.width == 430)

        let fullFrame = CGRect(x: 400, y: 300, width: 450, height: 500)
        let fromFull = try #require(PanelPlacement.layout(
            for: fullFrame, isCompact: false, expandedHeight: 500, previous: fromCompact, displays: [display]
        ))
        #expect(fromFull.width == 450)
        #expect(fromFull.compactWidth == 600)
    }

    @Test func aLayoutStoredBeforeTheCompactWidthExistedStillLoads() throws {
        let old = #"{"anchor":{"displayID":"BUILTIN","x":0.5,"y":0.02},"isCompact":true,"width":420,"expandedHeight":500}"#
        let layout = try JSONDecoder().decode(PanelLayout.self, from: Data(old.utf8))
        #expect(layout.width == 420)
        #expect(layout.compactWidth == Double(PanelPlacement.compactDefaultWidth))
        #expect(layout.isCompact)
    }
}

@Suite("What an Answer request quotes")
struct AskedQuestionTests {
    private func turn(_ speaker: MeetingSpeaker, _ text: String, at start: TimeInterval) -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, start: start, end: start + 4, text: text, segmentIDs: ["\(start)"], isPending: false, id: "\(start)")
    }

    @Test func itIsTheLastThingTheOtherSideSaid() {
        let turns = [
            turn(.them, "So the key is scoped per customer, right?", at: 1),
            turn(.me, "Yes, per customer.", at: 6),
            turn(.them, "And after a day?", at: 10),
            turn(.me, "Let me check that.", at: 14)
        ]
        #expect(AskedQuestion.latest(in: turns, partial: nil) == "And after a day?")
    }

    @Test func wordsStillBeingRecognisedAreNewerThanAnyFinishedTurn() {
        let turns = [turn(.them, "And after a day?", at: 10)]
        #expect(AskedQuestion.latest(in: turns, partial: "  and does it  cover refunds ") == "and does it cover refunds")
    }

    @Test func nothingSaidMeansNothingToQuote() {
        #expect(AskedQuestion.latest(in: [], partial: nil) == nil)
        #expect(AskedQuestion.latest(in: [turn(.me, "Hello?", at: 1)], partial: "  ") == nil)
    }

    @Test func aLongQuestionIsCutAtAWordAndEndsInAnEllipsis() throws {
        let words = Array(repeating: "retry", count: 60).joined(separator: " ")
        let cut = try #require(AskedQuestion.excerpt(words))
        #expect(cut.count <= AskedQuestion.limit)
        #expect(cut.hasSuffix("\u{2026}"))
        #expect(!cut.dropLast().contains("\u{2026}"))
        #expect(cut.dropLast().split(separator: " ").allSatisfy { $0 == "retry" })
    }

    @Test func aShortOneIsKeptAsItIsOnOneLine() {
        #expect(AskedQuestion.excerpt("Is the key\nscoped per  customer?") == "Is the key scoped per customer?")
    }
}

@Suite("Repeated requests")
struct RepeatedRequestTests {
    @Test func theSameKeyTwiceWithNothingNewSaidIsIgnored() {
        #expect(RepeatedRequest.shouldIgnore(.answerLastQuestion, inFlight: .answerLastQuestion, sentAtRevision: 7, currentRevision: 7))
        #expect(RepeatedRequest.shouldIgnore(.question("a"), inFlight: .question("a"), sentAtRevision: 0, currentRevision: 0))
    }

    @Test func somethingSaidSinceMakesItANewRequest() {
        #expect(!RepeatedRequest.shouldIgnore(.answerLastQuestion, inFlight: .answerLastQuestion, sentAtRevision: 7, currentRevision: 8))
    }

    @Test func anotherKeyOrNothingInFlightIsNeverIgnored() {
        #expect(!RepeatedRequest.shouldIgnore(.whatToSayNow, inFlight: .answerLastQuestion, sentAtRevision: 7, currentRevision: 7))
        #expect(!RepeatedRequest.shouldIgnore(.answerLastQuestion, inFlight: nil, sentAtRevision: 7, currentRevision: 7))
        #expect(!RepeatedRequest.shouldIgnore(.question("a"), inFlight: .question("b"), sentAtRevision: 7, currentRevision: 7))
    }
}

@Suite("Names and one-time lines")
struct PanelWordingTests {
    @Test func theFiveKeysHaveOneNameEverywhere() {
        #expect(MeetingAction.answerLastQuestion.title == "Answer")
        #expect(MeetingAction.whatToSayNow.title == "Say next")
        #expect(MeetingAction.screenshot(question: nil).title == "Screen")
        #expect(MeetingAction.catchUp.title == "Catch up")
        #expect(MeetingAction.recap(minutes: nil).title == "Catch up")
        #expect(MeetingAction.question("x").title == "Question")
    }

    @Test func catchUpRecapsTheLastFiveMinutes() {
        #expect(MeetingAction.catchUp == .recap(minutes: 5))
        let request = MeetingPrompt.request(for: .catchUp, spokenLanguage: "English", answerLanguage: "English")
        #expect(request.contains("the last 5 minutes"))
        #expect(MeetingPrompt.request(for: .recap(minutes: nil), spokenLanguage: "English", answerLanguage: "English").contains("the meeting so far"))
    }

    @Test func stopSaysWhatWillHappenToTheRecording() {
        #expect(MeetingLabels.stop(summarizes: true) == "Stop and summarize")
        #expect(MeetingLabels.stop(summarizes: false) == "Stop and save")
        #expect(MeetingLabels.stopMenuBarItem(summarizes: true) == "Stop and Summarize")
        #expect(MeetingLabels.stopMenuBarItem(summarizes: false) == "Stop and Save")
    }

    @Test func theMicrophoneItemSaysItStopsTranscribingNotTheCall() {
        #expect(MeetingLabels.microphoneTranscription(isOff: false) == "Stop transcribing my microphone")
        #expect(MeetingLabels.microphoneTranscription(isOff: true) == "Transcribe my microphone again")
        #expect(!MeetingLabels.microphoneTranscription(isOff: false).lowercased().contains("mute"))
    }

    @Test func theOneDisplayLineNamesTheShortcutOnlyWhenThereIsOne() {
        #expect(PanelHint.oneDisplay(hideShortcut: "⌃⌥M")
            == "One display: sharing your entire screen can show this panel. Share a window instead, or hide it with ⌃⌥M.")
        #expect(PanelHint.oneDisplay(hideShortcut: nil)
            == "One display: sharing your entire screen can show this panel. Share a window instead, or hide it.")
        #expect(PanelHint.oneDisplay(hideShortcut: "  ").hasSuffix("or hide it."))
    }

    @Test func noWordingCallsThePanelHiddenInvisibleOrPrivate() {
        let lines = [PanelHint.oneDisplay(hideShortcut: "⌃⌥M"), PanelHint.keys(modifiers: "⌃⌥") ?? ""]
        for line in lines {
            for forbidden in ["invisible", "private", "hidden"] { #expect(!line.lowercased().contains(forbidden)) }
        }
    }

    @Test func theKeysLineNamesTheModifiersTheShortcutsShare() {
        #expect(PanelHint.keys(modifiers: "⌃⌥") == "Hold ⌃⌥ with these letters, from any app.")
        #expect(PanelHint.keys(modifiers: "") == nil)
        #expect(PanelHint.commonModifiers(of: ["⌃⌥A", "⌃⌥W", "⌃⌥S"]) == "⌃⌥")
        #expect(PanelHint.commonModifiers(of: ["⌃⌥A", "⌘⇧W"]) == "")
        #expect(PanelHint.commonModifiers(of: []) == "")
    }
}

@Suite("The answer card in the strip and on the icon")
struct AnswerCardPanelTests {
    @Test func theStripReadsTheAnswerAsRunningText() {
        var card = AnswerCard(action: .answerLastQuestion, askedAt: 1)
        card.apply(.finished(
            text: "**Yes: a retry with the same key returns the original charge.**\n\n- Keys are unique per customer.\n- After 24 h a new charge.",
            usage: ClaudeTurnUsage(), firstTokenLatency: 1, duration: 1
        ))
        #expect(card.compactText == "Yes: a retry with the same key returns the original charge. Keys are unique per customer. After 24 h a new charge.")
    }

    @Test func linesWithoutAnEndingAreSeparatedByADot() {
        var card = AnswerCard(action: .answerLastQuestion, askedAt: 1)
        card.apply(.finished(text: "**Only the web checkout**\n- Since March\n- Not the mobile apps", usage: ClaudeTurnUsage(), firstTokenLatency: nil, duration: 1))
        #expect(card.compactText == "Only the web checkout \u{00B7} Since March \u{00B7} Not the mobile apps")
    }

    @Test func onlyAnAnswerOrAFailureIsNewsWhileThePanelIsHidden() {
        var done = AnswerCard(action: .whatToSayNow, askedAt: 1)
        done.apply(.finished(text: "Ask about refunds.", usage: ClaudeTurnUsage(), firstTokenLatency: nil, duration: 1))
        var failed = AnswerCard(action: .whatToSayNow, askedAt: 1)
        failed.fail("Claude stopped responding.")
        var interrupted = AnswerCard(action: .whatToSayNow, askedAt: 1)
        interrupted.interrupt()
        let thinking = AnswerCard(action: .whatToSayNow, askedAt: 1)
        #expect(done.isNewsWhenHidden)
        #expect(failed.isNewsWhenHidden)
        #expect(!interrupted.isNewsWhenHidden)
        #expect(!thinking.isNewsWhenHidden)
    }

    @Test func aRateLimitWarningLeavesAOneLineNoticeOnTheCard() {
        var card = AnswerCard(action: .answerLastQuestion, askedAt: 1)
        card.apply(.rateLimitWarning(resetsAt: nil))
        #expect(card.notice == "Claude's usage limit is close.")
        #expect(card.state == .thinking)
    }
}

@Suite("The other side of the call")
struct OtherSideStatusTests {
    @Test func aCallThatHasNotStartedIsOnlyWaiting() {
        #expect(OtherSideStatus.evaluate(heardThem: false, microphoneHasSpoken: false, macAudioSeconds: 10) == .waiting)
        #expect(OtherSideStatus.evaluate(heardThem: false, microphoneHasSpoken: false, macAudioSeconds: 600) == .waiting)
    }

    @Test func theMicrophoneSpeakingAloneIsNotEnoughBeforeAMinuteOfMacAudio() {
        #expect(OtherSideStatus.evaluate(heardThem: false, microphoneHasSpoken: true, macAudioSeconds: 30) == .waiting)
        #expect(OtherSideStatus.evaluate(heardThem: false, microphoneHasSpoken: true, macAudioSeconds: 59.9) == .waiting)
    }

    @Test func aMinuteOfDeliveredSilenceAfterTheMicrophoneSpokeIsAProblem() {
        #expect(OtherSideStatus.evaluate(heardThem: false, microphoneHasSpoken: true, macAudioSeconds: 60) == .silent)
    }

    @Test func aQuietMacForTenMinutesWithTheMicrophoneSpeakingStaysWaiting() {
        // macOS delivers nothing while nothing plays, so no audio arrived however long the
        // recording has run: someone talking to a person in the room is not a broken capture.
        #expect(OtherSideStatus.evaluate(heardThem: false, microphoneHasSpoken: true, macAudioSeconds: 0) == .waiting)
    }

    @Test func anythingFromTheMacsAudioIsHeardWhateverElseIsTrue() {
        #expect(OtherSideStatus.evaluate(heardThem: true, microphoneHasSpoken: false, macAudioSeconds: 5) == .heard)
        #expect(OtherSideStatus.evaluate(heardThem: true, microphoneHasSpoken: true, macAudioSeconds: 900) == .heard)
    }

    @Test func theWordsDoNotAlarmWhileWaitingAndSayWhatIsWrongWhenSilent() {
        #expect(OtherSideStatus.waitingText == "Waiting for the other side…")
        #expect(OtherSideStatus.silentText == "Nothing is coming from this Mac's audio. The other side is not being transcribed.")
    }
}

@Suite("Telling the assistant the language changed")
struct LanguageChangeNoteTests {
    @Test func theNoteNamesTheNewLanguageAndLeavesRecapsAlone() {
        let note = MeetingPrompt.languageChangeNote(spoken: "Portuguese")
        #expect(note.contains("now spoken in Portuguese"))
        #expect(note.contains("everything else stays as it was"))
    }

    @Test func theNoteGoesFirstInTheNextRequestAndOnlyThere() {
        let with = MeetingPrompt.blocks(
            for: MeetingAgentRequest(action: .whatToSayNow, transcriptUpdate: "<transcript_update/>", languageNote: "NOTE"),
            spokenLanguage: "Portuguese", answerLanguage: "English"
        )
        #expect(with.count == 3)
        if case .text(let first) = with[0] { #expect(first == "NOTE") } else { Issue.record("the note is not first") }
        let without = MeetingPrompt.blocks(
            for: MeetingAgentRequest(action: .whatToSayNow, transcriptUpdate: "<transcript_update/>"),
            spokenLanguage: "Portuguese", answerLanguage: "English"
        )
        #expect(without.count == 2)
    }
}

@Suite("Notifications during a meeting")
struct NotificationPolicyTests {
    @Test func whileAMeetingIsLiveNothingPostsABannerOrPlaysASound() {
        let live = NotificationPolicy(meetingIsLive: true)
        #expect(!live.postsAgentAttention)
        #expect(!live.remindersAreLoud)
    }

    @Test func otherwiseTheyBehaveAsTheyAlwaysDid() {
        let idle = NotificationPolicy(meetingIsLive: false)
        #expect(idle.postsAgentAttention)
        #expect(idle.remindersAreLoud)
    }
}
