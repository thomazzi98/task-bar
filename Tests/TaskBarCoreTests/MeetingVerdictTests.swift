import Foundation
import Testing
@testable import TaskBarCore

@Suite("What becomes of a stopped recording")
struct RecordingVerdictTests {
    @Test func aShortRecordingThatCameToNothingIsDiscarded() {
        #expect(RecordingVerdict.decide(duration: 5, wordCount: 0, answerCount: 0, screenshotCount: 0) == .discard)
        // However much noise it caught.
        #expect(RecordingVerdict.decide(duration: 19.9, wordCount: 40, answerCount: 0, screenshotCount: 0) == .discard)
    }

    @Test func aLongRecordingIsKeptEvenWhenNothingWasTranscribed() {
        // Forty minutes of a muted microphone and a silent output.
        let verdict = RecordingVerdict.decide(duration: 2_400, wordCount: 0, answerCount: 0, screenshotCount: 0)
        #expect(verdict == .keep(hasTranscript: false))
        #expect(!verdict.hasTranscript)
    }

    @Test func aLongRecordingWithWordsHasATranscript() {
        let verdict = RecordingVerdict.decide(duration: 20, wordCount: 3, answerCount: 0, screenshotCount: 0)
        #expect(verdict == .keep(hasTranscript: true))
        #expect(verdict.hasTranscript)
    }

    @Test func aShortRecordingWithAnAnswerOrAScreenshotIsKept() {
        #expect(RecordingVerdict.decide(duration: 8, wordCount: 0, answerCount: 1, screenshotCount: 0) == .keep(hasTranscript: false))
        #expect(RecordingVerdict.decide(duration: 8, wordCount: 12, answerCount: 0, screenshotCount: 2) == .keep(hasTranscript: true))
    }

    @Test func aDiscardedRecordingHasNoTranscript() {
        #expect(!RecordingVerdict.discard.hasTranscript)
    }
}
