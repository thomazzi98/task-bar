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

    @Test func aLongAnswerGrowsTheRowToSixLinesAndNoFurther() {
        func height(_ lines: Int, size: CGFloat = 13) -> CGFloat {
            PanelPlacement.compactHeight(hasAnswer: true, isAsking: false, bodyPointSize: size, answerLines: lines)
        }
        // Up to three lines the strip is the size it always was, so a short answer does not make it jump.
        #expect(height(1) == 104)
        #expect(height(3) == 104)
        // From then on each line adds one line of the person's text size.
        let line: CGFloat = (13 * 1.24).rounded(.up)
        #expect(height(4) == 44 + 4 * line)
        #expect(height(6) == 44 + 6 * line)
        #expect(height(4) > height(3))
        // Longer than six lines is cut, not made taller.
        #expect(height(7) == height(6))
        #expect(height(40) == height(6))
        // A larger text size makes every line taller.
        #expect(height(5, size: 17) > height(5))
    }

    @Test func theLinesThatAreShownAreCutOnlyBeyondTheMaximum() {
        #expect(PanelPlacement.compactAnswerLayout(neededLines: 1) == (lines: 3, isCut: false))
        #expect(PanelPlacement.compactAnswerLayout(neededLines: 5) == (lines: 5, isCut: false))
        #expect(PanelPlacement.compactAnswerLayout(neededLines: 6) == (lines: 6, isCut: false))
        #expect(PanelPlacement.compactAnswerLayout(neededLines: 7) == (lines: 6, isCut: true))
    }

    @Test func theLongAnswerStillLeavesRoomForTheQuestionFieldAndANotice() {
        let plain = PanelPlacement.compactHeight(hasAnswer: true, isAsking: false, answerLines: 6)
        #expect(PanelPlacement.compactHeight(hasAnswer: true, isAsking: true, hasNotice: true, answerLines: 6)
            == plain + PanelPlacement.compactAskHeight + PanelPlacement.compactNoticeHeight)
        // Without an answer the lines do not matter: there is only the row saying what is going on.
        #expect(PanelPlacement.compactHeight(hasAnswer: false, isAsking: false, answerLines: 6) == 58)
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

    @Test func rememberingACardAfterACompactMeetingKeepsTheWidthOfTheStrip() throws {
        // The person made the strip 600 wide. Their meeting ends, and the Done card (as wide as the
        // full panel, 400) is moved and hidden: that must not become the strip's width.
        let stored = PanelLayout(
            anchor: PanelAnchor(displayID: "BUILTIN", x: 0.5, y: 0.01), isCompact: true, width: 400, compactWidth: 600
        )
        let card = CGRect(x: 500, y: 500, width: 400, height: 268)
        let remembered = try #require(PanelPlacement.layout(
            for: card, isCompact: true, frameIsCompact: false, expandedHeight: 480, previous: stored, displays: [display]
        ))
        #expect(remembered.compactWidth == 600)
        #expect(remembered.width == 400)
        // The mode is the person's, so the next meeting still opens as a strip.
        #expect(remembered.isCompact)
        // The position is what moving the card changed.
        #expect(remembered.anchor.y > stored.anchor.y)

        // A card that was resized is the full panel's new width, not the strip's.
        let wider = CGRect(x: 450, y: 600, width: 500, height: 268)
        let resized = try #require(PanelPlacement.layout(
            for: wider, isCompact: true, frameIsCompact: false, expandedHeight: 480, previous: stored, displays: [display]
        ))
        #expect(resized.width == 500)
        #expect(resized.compactWidth == 600)

        // While the strip itself is on screen it is still the strip's width that is remembered.
        let strip = CGRect(x: 400, y: 700, width: 640, height: 104)
        let fromStrip = try #require(PanelPlacement.layout(
            for: strip, isCompact: true, frameIsCompact: true, expandedHeight: 480, previous: stored, displays: [display]
        ))
        #expect(fromStrip.compactWidth == 640)
        #expect(fromStrip.width == 400)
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

    @Test func aLongOneKeepsItsEndAtAWordBoundaryLedByAnEllipsis() throws {
        let words = (1...60).map { "word\($0)" }.joined(separator: " ")
        let cut = try #require(AskedQuestion.excerpt(words))
        #expect(cut.count <= AskedQuestion.limit)
        #expect(cut.hasPrefix("\u{2026}"))
        #expect(!cut.dropFirst().contains("\u{2026}"))
        #expect(cut.hasSuffix("word60"))
        // Whole words only: what is left of a word the cut went through is dropped.
        let kept = cut.dropFirst().split(separator: " ")
        #expect(kept.allSatisfy { $0.hasPrefix("word") && Int($0.dropFirst(4)) != nil })
        #expect(kept.count > 10)
    }

    @Test func theQuestionAtTheEndOfALongTurnIsWhatTheCardQuotes() throws {
        // About fourteen seconds of speech that ends in the question being asked.
        let lead = "So we went through the whole rollout plan again and the staging results looked fine and the error budget is intact and the dashboards are green"
        let question = "but what would you do about the rate limit on the payments endpoint?"
        let turns = [turn(.them, "\(lead), \(question)", at: 2)]
        let quote = try #require(AskedQuestion.latest(in: turns, partial: nil))
        #expect(quote.hasSuffix(question))
        #expect(!quote.contains("rollout"))
        #expect(quote.count <= AskedQuestion.limit)
    }

    @Test func aTextExactlyAtTheLimitIsNotCut() throws {
        let text = String(repeating: "a", count: AskedQuestion.limit)
        #expect(AskedQuestion.excerpt(text) == text)
        let over = try #require(AskedQuestion.excerpt(text + "a"))
        #expect(over.count <= AskedQuestion.limit)
        #expect(over.hasPrefix("\u{2026}"))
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
        #expect(MeetingLabels.microphoneTranscription(isOff: false) == "Don't transcribe my microphone")
        #expect(MeetingLabels.microphoneTranscription(isOff: true) == "Transcribe my microphone again")
        #expect(!MeetingLabels.microphoneTranscription(isOff: false).lowercased().contains("mute"))
        // The menu item must not sit beside Stop as its twin ("Stop transcribing…" / "Stop and save").
        #expect(!MeetingLabels.microphoneTranscription(isOff: false).hasPrefix("Stop"))
    }

    @Test func theBadgeSaysWhatTaskBarStoppedDoingAndNotThatThePersonIsMuted() {
        #expect(MeetingLabels.microphoneOff == "Not transcribing me")
        for word in ["mic off", "muted", "mute"] { #expect(!MeetingLabels.microphoneOff.lowercased().contains(word)) }
    }

    @Test func theRecordPillSaysWhatItWillDo() {
        #expect(MeetingLabels.recordPillHelp(language: .portugueseBrazil, presetName: nil) == "Record this meeting in Portuguese")
        #expect(MeetingLabels.recordPillHelp(language: .englishUS, presetName: "Client call") == "Record this meeting in English, preset Client call")
        #expect(MeetingLabels.recordPillHelp(language: .englishUS, presetName: "  ") == "Record this meeting in English")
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

@Suite("Lines the panel says once")
struct OneTimeHintsTests {
    @Test func aFirstRecordingOnOneDisplayDuesBothInTheOrderTheyAreRead() {
        var hints = OneTimeHints()
        hints.recordingDidStart(displayCount: 1)
        #expect(hints.visible == [.sharing, .keys])
        // Nothing is seen until the panel draws it.
        #expect(hints.seen.isEmpty)
    }

    @Test func withTwoDisplaysThereIsNothingToSayAboutSharing() {
        var hints = OneTimeHints()
        hints.recordingDidStart(displayCount: 2)
        #expect(hints.visible == [.keys])
    }

    @Test func theKeysHintWaitsBehindTheSharingOneInTheStripInsteadOfBeingUsedUp() {
        // The compact strip draws the first notice only. Both were due, but only one was shown.
        var hints = OneTimeHints()
        hints.recordingDidStart(displayCount: 1)
        let first = hints.visible[0]
        let firstShown = hints.didDisplay(first)
        #expect(firstShown)
        #expect(hints.seen == [.sharing])
        #expect(!hints.seen.contains(.keys))

        // Once the first is closed the keys line takes its place, and is seen only then.
        hints.dismiss(.sharing)
        #expect(hints.visible == [.keys])
        let keysShown = hints.didDisplay(.keys)
        #expect(keysShown)
        #expect(hints.seen == [.sharing, .keys])
    }

    @Test func aHintNeverShownIsDueAgainOnTheNextRecording() {
        var hints = OneTimeHints()
        hints.recordingDidStart(displayCount: 1)
        hints.didDisplay(.sharing)
        // The recording ends with the keys line never drawn (the panel stayed hidden, or the strip had no room).
        hints.recordingDidStart(displayCount: 1)
        #expect(hints.visible == [.keys])
    }

    @Test func aHintSeenIsNeverDueAgain() {
        var hints = OneTimeHints(seen: [.sharing, .keys])
        hints.recordingDidStart(displayCount: 1)
        #expect(hints.visible.isEmpty)
    }

    @Test func drawingItTwiceOnlyCountsOnce() {
        var hints = OneTimeHints()
        hints.recordingDidStart(displayCount: 2)
        let first = hints.didDisplay(.keys)
        let again = hints.didDisplay(.keys)
        #expect(first)
        #expect(!again)
        // A hint that is not due on this recording cannot be marked by drawing it.
        let notDue = hints.didDisplay(.sharing)
        #expect(!notDue)
        #expect(hints.seen == [.keys])
    }

    @Test func dismissingMakesItSeenEvenIfNoOneAskedWhetherItWasDrawn() {
        var hints = OneTimeHints()
        hints.recordingDidStart(displayCount: 2)
        let newlySeen = hints.dismiss(.keys)
        #expect(newlySeen)
        #expect(hints.visible.isEmpty)
        #expect(hints.seen == [.keys])
    }
}
