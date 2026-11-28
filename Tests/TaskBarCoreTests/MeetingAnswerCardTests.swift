import Foundation
import Testing
@testable import TaskBarCore

@Suite("Answer card")
struct AnswerCardTests {
    private func card(_ action: MeetingAction = .answerLastQuestion, question: String? = nil) -> AnswerCard {
        AnswerCard(action: action, question: question, askedAt: 751)
    }

    private let usage = ClaudeTurnUsage(inputTokens: 1_200, outputTokens: 80, cacheReadTokens: 900, cacheWriteTokens: 30, costUSD: 0.0042)

    @Test func startsThinkingAndStreamsTheAnswer() {
        var card = card()
        #expect(card.state == .thinking)
        #expect(card.isInFlight)

        card.apply(.answer("**Yes: a retry"))
        #expect(card.state == .streaming)
        card.apply(.answer("**Yes: a retry with the same key returns the original charge.**"))
        #expect(card.text == "**Yes: a retry with the same key returns the original charge.**")
        #expect(card.isInFlight)
    }

    @Test func finishingKeepsTheFinalTextTheUsageAndTheLatencies() {
        var card = card()
        card.apply(.answer("partial"))
        card.apply(.finished(text: "The full answer.", usage: usage, firstTokenLatency: 1.4, duration: 3.2))
        #expect(card.state == .done)
        #expect(card.text == "The full answer.")
        #expect(card.usage == usage)
        #expect(card.firstTokenLatency == 1.4)
        #expect(card.duration == 3.2)
        #expect(card.isFinished)
    }

    @Test func anEmptyFinalTextKeepsWhatWasStreamed() {
        var card = card()
        card.apply(.answer("streamed"))
        card.apply(.finished(text: "", usage: usage, firstTokenLatency: nil, duration: 1))
        #expect(card.text == "streamed")
        #expect(card.state == .done)
    }

    @Test func aToolTurnsEmptyTextDoesNotBlankTheAnswer() {
        var card = card()
        card.apply(.answer("Reading the file"))
        card.apply(.answer(""))
        #expect(card.text == "Reading the file")
    }

    @Test func activityShowsUntilTheNextTextArrives() {
        var card = card()
        card.apply(.activity("Searching the files"))
        #expect(card.activity == "Searching the files")
        #expect(card.state == .thinking)
        card.apply(.answer("Found it"))
        #expect(card.activity == nil)
    }

    @Test func interruptingKeepsThePartialAnswer() {
        var card = card()
        card.apply(.answer("Half an ans"))
        card.interrupt()
        #expect(card.state == .interrupted)
        #expect(card.text == "Half an ans")
        #expect(card.isFinished)
    }

    @Test func aFinishedCardIgnoresLateEvents() {
        var done = card()
        done.apply(.finished(text: "Final", usage: usage, firstTokenLatency: 1, duration: 2))
        done.apply(.answer("late chunk"))
        done.interrupt()
        done.fail("late failure")
        #expect(done.text == "Final")
        #expect(done.state == .done)

        var interrupted = card()
        interrupted.apply(.answer("one"))
        interrupted.interrupt()
        interrupted.apply(.answer("one two"))
        interrupted.apply(.finished(text: "one two three", usage: usage, firstTokenLatency: 1, duration: 2))
        #expect(interrupted.text == "one")
        #expect(interrupted.state == .interrupted)
    }

    @Test func aFailureKeepsWhatArrivedAndSaysWhy() {
        var card = card()
        card.apply(.answer("Starting to"))
        card.fail("Claude stopped responding.")
        #expect(card.state == .failed("Claude stopped responding."))
        #expect(card.text == "Starting to")
    }

    @Test func aFailureTheCLIAlsoStreamedAsTextIsShownOnce() {
        // A model the CLI cannot use arrives as the assistant's text and then as the turn's error.
        let message = "There's an issue with the selected model (claude-nonexistent-9). It may not exist or you may not have access to it."
        var card = card()
        card.apply(.answer(message))
        card.fail(message)
        #expect(card.state == .failed(message))
        #expect(card.text == "")
    }

    @Test func theFirstLineLosesItsEmphasisMarkers() {
        var card = card()
        card.apply(.answer("\n**Yes: a retry returns the original charge.**\n\n- Keys are unique per customer."))
        #expect(card.firstLine == "Yes: a retry returns the original charge.")
        #expect(self.card().firstLine == "")
    }

    @Test func theStripNamesEveryKindOfCardExceptAnAnswer() {
        // A recap or a suggestion in the strip must not read as the answer to the question above it.
        #expect(card(.answerLastQuestion).compactKind == nil)
        #expect(card(.whatToSayNow).compactKind == "Say next")
        #expect(card(.catchUp).compactKind == "Catch up")
        #expect(card(.screenshot(question: nil)).compactKind == "Screen")
        #expect(card(.question("Why?")).compactKind == "Question")
        // The name is the one the buttons carry.
        for action in [MeetingAction.whatToSayNow, .catchUp, .screenshot(question: nil)] {
            #expect(card(action).compactKind == action.title)
        }
    }

    @Test func theStripLineIsTheKindThenTheAnswerAsRunningText() {
        var recap = card(.catchUp)
        recap.apply(.answer("**The team is agreeing on retries.**\n\n- Keys are per customer.\n- Expiry is open."))
        #expect(recap.compactLine == "Catch up · The team is agreeing on retries. Keys are per customer. Expiry is open.")
        var answer = card(.answerLastQuestion)
        answer.apply(.answer("**Yes.**"))
        // An Answer says what it is by being the answer: nothing in front of it.
        #expect(answer.compactLine == "Yes.")
    }

    @Test func theQuestionACardAnsweredIsKeptForTheTooltip() {
        #expect(card(.answerLastQuestion, question: "  And after a day?  ").askedQuestion == "And after a day?")
        #expect(card(.catchUp).askedQuestion == nil)
        #expect(card(.answerLastQuestion, question: "   ").askedQuestion == nil)
    }
}

@Suite("Meeting assistant log")
struct MeetingAssistantLogTests {
    private let usage = ClaudeTurnUsage(inputTokens: 1_200, outputTokens: 80, cacheReadTokens: 900, cacheWriteTokens: 30, costUSD: 0.0042)

    private func finished(_ action: MeetingAction, question: String? = nil, text: String = "**Yes.**\n- Because.") -> AnswerCard {
        var card = AnswerCard(action: action, question: question, askedAt: 751)
        card.apply(.finished(text: text, usage: usage, firstTokenLatency: 1.4, duration: 3.2))
        return card
    }

    @Test func anEntryHasTheTimeTheActionAndTheAnswer() {
        let entry = MeetingAssistantLog.entry(for: finished(.answerLastQuestion))
        #expect(entry == "\n## [12:31] Answer\n\n**Yes.**\n- Because.\n")
    }

    @Test func aTypedQuestionIsQuotedOnOneLine() {
        let entry = MeetingAssistantLog.entry(for: finished(.question("What was\nthe price?"), question: "What was\nthe price?"))
        #expect(entry.contains("## [12:31] Question"))
        #expect(entry.contains("> What was the price?"))
    }

    @Test func aScreenshotIsNamed() {
        var card = finished(.screenshot(question: nil))
        card.screenshotPath = "screenshots/001-00h12m31.jpg"
        #expect(MeetingAssistantLog.entry(for: card).contains("_Screenshot: screenshots/001-00h12m31.jpg_"))
    }

    @Test func anInterruptedAnswerIsMarkedAndAFailureSaysSo() {
        var interrupted = AnswerCard(action: .recap(minutes: nil), askedAt: 60)
        interrupted.apply(.answer("Half"))
        interrupted.interrupt()
        let marked = MeetingAssistantLog.entry(for: interrupted)
        #expect(marked.contains("Half"))
        #expect(marked.contains("_Interrupted._"))

        var failed = AnswerCard(action: .whatToSayNow, askedAt: 60)
        failed.fail("Claude Code is not signed in.")
        #expect(MeetingAssistantLog.entry(for: failed).contains("_The assistant could not answer: Claude Code is not signed in._"))
    }

    @Test func aTurnLineHoldsMeasurementsAndNoText() throws {
        let line = MeetingAssistantLog.turnLine(for: finished(.answerLastQuestion, question: "secret question", text: "secret answer"))
        #expect(!line.contains("secret"))
        let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(object["action"] as? String == "answer_last_question")
        #expect(object["outcome"] as? String == "done")
        #expect(object["at"] as? Double == 751)
        #expect(object["firstToken"] as? Double == 1.4)
        #expect(object["inputTokens"] as? Int == 1_200)
        #expect(object["outputTokens"] as? Int == 80)
        #expect(!line.contains("\n"))
    }

    @Test func aTurnLineNamesTheModelThatAnswered() throws {
        var card = finished(.explain)
        card.model = "claude-opus-5-5"
        let object = try #require(JSONSerialization.jsonObject(with: Data(MeetingAssistantLog.turnLine(for: card).utf8)) as? [String: Any])
        #expect(object["model"] as? String == "claude-opus-5-5")

        // A turn from before the model was recorded simply has no key.
        card.model = nil
        let bare = try #require(JSONSerialization.jsonObject(with: Data(MeetingAssistantLog.turnLine(for: card).utf8)) as? [String: Any])
        #expect(bare["model"] == nil)
    }

    @Test func aFailedTurnLineCarriesTheErrorCut() throws {
        var card = AnswerCard(action: .explain, askedAt: 5)
        card.fail(String(repeating: "x", count: 500))
        let object = try #require(JSONSerialization.jsonObject(with: Data(MeetingAssistantLog.turnLine(for: card).utf8)) as? [String: Any])
        #expect(object["outcome"] as? String == "failed")
        #expect((object["error"] as? String)?.count == 200)
    }

    @Test func screenshotsAreNamedByNumberAndMeetingTime() {
        #expect(MeetingAssistantLog.screenshotFileName(index: 3, offset: 2_467.9) == "003-00h41m07.jpg")
        #expect(MeetingAssistantLog.screenshotFileName(index: 12, offset: 3_725) == "012-01h02m05.jpg")
        #expect(MeetingAssistantLog.screenshotFileName(index: 1, offset: -4) == "001-00h00m00.jpg")
    }

    @Test func theFileHeaderIsPlainMarkdown() {
        #expect(MeetingAssistantLog.fileHeader.hasPrefix("# Assistant"))
    }
}

@Suite("Transcript cursor merge")
struct TranscriptCursorMergeTests {
    @Test func mergingNeverMovesBackwards() {
        let current = TranscriptCursor(sentThrough: ["me": 7, "them": 12])
        let late = TranscriptCursor(sentThrough: ["me": 5, "them": 14])
        let merged = current.advanced(to: late)
        #expect(merged.sentThrough == ["me": 7, "them": 14])
    }

    @Test func aSpeakerNotSeenBeforeIsAdded() {
        let merged = TranscriptCursor().advanced(to: TranscriptCursor(sentThrough: ["them": 0]))
        #expect(merged.sentThrough == ["them": 0])
        #expect(TranscriptCursor(sentThrough: ["me": 2]).advanced(to: TranscriptCursor()).sentThrough == ["me": 2])
    }
}
