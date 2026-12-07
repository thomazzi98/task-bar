import Foundation
import Testing
@testable import TaskBarCore

@Suite("Dictation refinement")
struct DictationRefinementTests {
    private let live = "abre um pulo recu este"
    private let better = "Abre um pull request."

    private func replace(
        head: String = "Nota: ", tail: String = "", singleLine: Bool = false, current: String? = nil
    ) -> DictationText.Composition? {
        let written = DictationText.compose(head: head, spoken: live, tail: tail, singleLine: singleLine).text
        return DictationRefinement.replacing(
            live: live, with: better, head: head, tail: tail, singleLine: singleLine, in: current ?? written
        )
    }

    @Test func aFieldLeftAsDictationLeftItTakesTheRefinedWords() {
        let result = replace()
        #expect(result?.text == "Nota: Abre um pull request.")
        #expect(result?.caretOffset == "Nota: Abre um pull request.".utf16.count)
    }

    @Test func wordsInTheMiddleOfTheFieldKeepWhatFollowsThem() {
        let result = replace(head: "Primeiro ", tail: " e depois o resto")
        #expect(result?.text == "Primeiro Abre um pull request. e depois o resto")
    }

    @Test func aSingleLineFieldStaysOnOneLine() {
        let multi = DictationRefinement.replacing(
            live: "um\ndois", with: "Um.\nDois.", head: "", tail: "", singleLine: true, in: "um dois"
        )
        #expect(multi?.text == "Um. Dois.")
    }

    @Test func aFieldThePersonEditedInTheWordsIsLeftAlone() {
        #expect(replace(current: "Nota: abre um pulo recu este agora") == nil)
        #expect(replace(current: "Nota: abre um pull request") == nil)
    }

    @Test func aFieldThePersonEditedElsewhereIsLeftAloneToo() {
        #expect(replace(current: "Nota importante: abre um pulo recu este") == nil)
        #expect(replace(current: "Nota: abre um pulo recu este!") == nil)
        #expect(replace(current: "") == nil)
    }

    @Test func aFieldThatChangedAndChangedBackIsStillTheirs() {
        // Equal text is all that is known, and equal text is what dictation left.
        #expect(replace(current: "Nota: abre um pulo recu este") != nil)
    }

    @Test func dictationIsSentInPiecesOfAtMostTwentyFiveSeconds() {
        let samples = [Int16](repeating: 4_000, count: 16_000 * 60)
        let pieces = DictationRefinement.pieces(of: samples)
        #expect(pieces.count == 3)
        #expect(pieces.allSatisfy { $0.count <= 16_000 * 25 })
        #expect(pieces.reduce(0) { $0 + $1.count } == samples.count)
        #expect(DictationRefinement.pieces(of: []).isEmpty)
        #expect(DictationRefinement.pieces(of: [Int16](repeating: 4_000, count: 16_000 * 10)).count == 1)
    }

    @Test func aScrapAtTheEndOfADictationIsNotSentOnItsOwn() {
        // 25.5 s: the last half second used to be a request, answered with a guess.
        let samples = [Int16](repeating: 4_000, count: 16_000 * 25 + 8_000)
        let pieces = DictationRefinement.pieces(of: samples)
        #expect(pieces.count == 1)
        #expect(pieces[0].count == samples.count)
    }

    @Test func aSilentPieceOfADictationIsNotSent() {
        // Speech, then a minute of nothing (a microphone left on), then a little speech.
        var samples = [Int16](repeating: 4_000, count: 16_000 * 20)
        samples += [Int16](repeating: 0, count: 16_000 * 30)
        samples += [Int16](repeating: 4_000, count: 16_000 * 6)
        let pieces = DictationRefinement.pieces(of: samples)
        #expect(!pieces.isEmpty)
        #expect(pieces.count < SpeechChunker.ranges(of: samples, maximumSeconds: DictationRefinement.pieceSeconds).count)
        #expect(pieces.allSatisfy { piece in piece.contains { $0 != 0 } })
        #expect(DictationRefinement.pieces(of: [Int16](repeating: 0, count: 16_000 * 40)).isEmpty)
    }

    @Test func theLimitsAreWrittenDown() {
        #expect(DictationRefinement.maximumSeconds == 600)
        #expect(DictationRefinement.minimumSeconds < 1)
        #expect(DictationRefinement.pieceSeconds == 25)
    }
}
