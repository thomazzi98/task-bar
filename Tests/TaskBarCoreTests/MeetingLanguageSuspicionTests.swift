import Foundation
import Testing
@testable import TaskBarCore

@Suite("A language that may be wrong")
struct LanguageSuspicionTests {
    private func heard(seconds: TimeInterval, confidence: Double, characters: Int = 200) -> RecognitionConfidence {
        var result = RecognitionConfidence()
        result.add(speechSeconds: seconds, confidence: confidence, characters: characters)
        return result
    }

    @Test func confidenceIsWeighedByHowMuchTextEachResultHad() {
        var confidence = RecognitionConfidence()
        #expect(confidence.mean == nil)
        confidence.add(speechSeconds: 5, confidence: 1.0, characters: 100)
        confidence.add(speechSeconds: 5, confidence: 0.0, characters: 300)
        #expect(confidence.mean == 0.25)
        #expect(confidence.speechSeconds == 10)
    }

    @Test func emptyOrMeaninglessResultsAreIgnored() {
        var confidence = RecognitionConfidence()
        confidence.add(speechSeconds: 0, confidence: 0.1, characters: 10)
        confidence.add(speechSeconds: 4, confidence: 0.1, characters: 0)
        confidence.add(speechSeconds: 4, confidence: .nan, characters: 10)
        #expect(confidence.mean == nil)
        #expect(confidence.speechSeconds == 0)
    }

    @Test func portugueseHeardByTheEnglishModelIsFlaggedAfterTwentySecondsOfSpeech() {
        // What was measured: 0.16 and 0.26 for the wrong language, 0.89 and 0.96 for the right one.
        #expect(LanguageSuspicion.suggestion(for: .englishUS, confidence: heard(seconds: 20, confidence: 0.26)) == .portugueseBrazil)
        #expect(LanguageSuspicion.suggestion(for: .englishUS, confidence: heard(seconds: 40, confidence: 0.16)) == .portugueseBrazil)
    }

    @Test func nothingIsFlaggedBeforeEnoughSpeechOrWhenTheConfidenceIsGood() {
        #expect(LanguageSuspicion.suggestion(for: .englishUS, confidence: heard(seconds: 19.9, confidence: 0.1)) == nil)
        #expect(LanguageSuspicion.suggestion(for: .englishUS, confidence: heard(seconds: 60, confidence: 0.89)) == nil)
        #expect(LanguageSuspicion.suggestion(for: .englishUS, confidence: heard(seconds: 60, confidence: 0.5)) == nil)
        #expect(LanguageSuspicion.suggestion(for: .englishUS, confidence: RecognitionConfidence()) == nil)
    }

    @Test func englishHeardByThePortugueseModelDoesNotSeparateAndIsNeverFlagged() {
        // 0.76 and 0.80 against 0.90 and 0.96: too close to a hard recording of Portuguese.
        for confidence in [0.1, 0.4, 0.76, 0.8] {
            #expect(LanguageSuspicion.suggestion(for: .portugueseBrazil, confidence: heard(seconds: 120, confidence: confidence)) == nil)
        }
    }

    @Test func theQuestionNamesBothLanguagesPlainly() {
        #expect(LanguageSuspicion.question(current: .englishUS, suggested: .portugueseBrazil) == "This may not be English. Switch to Portuguese?")
        #expect(LanguageSuspicion.question(current: .portugueseBrazil, suggested: .englishUS) == "This may not be Portuguese. Switch to English?")
    }
}
