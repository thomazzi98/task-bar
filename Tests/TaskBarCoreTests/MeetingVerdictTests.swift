import Foundation
import Testing
@testable import TaskBarCore

@Suite("What becomes of a stopped recording")
struct RecordingVerdictTests {
    @Test func aShortRecordingThatCameToNothingIsDiscarded() {
        #expect(RecordingVerdict.decide(duration: 5, wordCount: 0, answerCount: 0, screenshotCount: 0) == .discard)
        #expect(RecordingVerdict.decide(duration: 19.9, wordCount: 4, answerCount: 0, screenshotCount: 0) == .discard)
    }

    @Test func aFifteenSecondTestThatWasHeardIsKeptButNotSummarised() {
        // "Is it hearing me?": a few sentences, and nothing else.
        let verdict = RecordingVerdict.decide(duration: 15, wordCount: 22, answerCount: 0, screenshotCount: 0)
        #expect(verdict == .keep(hasTranscript: true, isShort: true))
        #expect(verdict.hasTranscript)
        #expect(!verdict.isWorthSummarizing)
        #expect(verdict.toast == "Saved. It is too short to summarize.")
        #expect(RecordingVerdict.decide(duration: 19.9, wordCount: 5, answerCount: 0, screenshotCount: 0) == .keep(hasTranscript: true, isShort: true))
    }

    @Test func aLongRecordingIsKeptEvenWhenNothingWasTranscribed() {
        // Forty minutes of a muted microphone and a silent output.
        let verdict = RecordingVerdict.decide(duration: 2_400, wordCount: 0, answerCount: 0, screenshotCount: 0)
        #expect(verdict == .keep(hasTranscript: false, isShort: false))
        #expect(!verdict.hasTranscript)
        #expect(!verdict.isWorthSummarizing)
        #expect(verdict.toast == "Nothing was transcribed. The meeting is saved.")
    }

    @Test func aLongRecordingWithWordsIsSummarisedAndNeedsNoToast() {
        let verdict = RecordingVerdict.decide(duration: 20, wordCount: 3, answerCount: 0, screenshotCount: 0)
        #expect(verdict == .keep(hasTranscript: true, isShort: false))
        #expect(verdict.isWorthSummarizing)
        #expect(verdict.toast == nil)
    }

    @Test func aShortRecordingWithAnAnswerOrAScreenshotIsKept() {
        #expect(RecordingVerdict.decide(duration: 8, wordCount: 0, answerCount: 1, screenshotCount: 0) == .keep(hasTranscript: false, isShort: true))
        #expect(RecordingVerdict.decide(duration: 8, wordCount: 2, answerCount: 0, screenshotCount: 2) == .keep(hasTranscript: true, isShort: true))
    }

    @Test func aDiscardedRecordingHasNoTranscriptAndSaysWhy() {
        #expect(!RecordingVerdict.discard.hasTranscript)
        #expect(!RecordingVerdict.discard.isWorthSummarizing)
        #expect(RecordingVerdict.discard.toast == "Nothing was said, so the recording was discarded.")
    }
}
