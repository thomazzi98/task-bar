import Foundation
import Testing
@testable import TaskBarCore

@Suite("Speech chunker")
struct SpeechChunkerTests {
    /// Loud audio (a square wave) with silence at the given seconds, 100 samples a second.
    private func audio(seconds: Int, quietAt quiet: [ClosedRange<Double>]) -> [Int16] {
        (0..<(seconds * 100)).map { index in
            let time = Double(index) / 100
            if quiet.contains(where: { $0.contains(time) }) { return 0 }
            return index % 2 == 0 ? 8_000 : -8_000
        }
    }

    @Test func aStretchThatFitsIsOnePiece() {
        let samples = audio(seconds: 8, quietAt: [])
        #expect(SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 10) == [0..<800])
        #expect(SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 8) == [0..<800])
    }

    @Test func nothingMakesNoPieces() {
        #expect(SpeechChunker.ranges(of: [], sampleRate: 100).isEmpty)
    }

    @Test func aLongStretchIsCutAtTheQuietestPointBeforeTheLimit() throws {
        // 25 s of speech with a pause at 8.0-8.4 and another at 17.5-17.9.
        let samples = audio(seconds: 25, quietAt: [8.0...8.4, 17.5...17.9])
        let ranges = SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 10, searchSeconds: 3)
        #expect(ranges.count == 3)
        let firstCut = try #require(ranges.first?.upperBound)
        #expect(firstCut >= 800 && firstCut <= 840)
        let secondCut = ranges[1].upperBound
        #expect(secondCut >= 1750 && secondCut <= 1790)
    }

    @Test func thePiecesCoverEverythingInOrderAndNoneIsTooLong() {
        let samples = audio(seconds: 37, quietAt: [9.5...9.7])
        let ranges = SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 10)
        #expect(ranges.first?.lowerBound == 0)
        #expect(ranges.last?.upperBound == samples.count)
        for (previous, next) in zip(ranges, ranges.dropFirst()) { #expect(previous.upperBound == next.lowerBound) }
        #expect(ranges.allSatisfy { $0.count <= 1_000 && !$0.isEmpty })
    }

    @Test func withoutAPauseTheCutIsAtTheLimitNotInsideTheSearchedWindowsStart() {
        let samples = audio(seconds: 15, quietAt: [])
        let ranges = SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 10, searchSeconds: 3)
        #expect(ranges.count == 2)
        // Every window is equally loud, and the later one wins, so the piece is as long as it can be.
        #expect(ranges[0].count >= 990)
    }

    @Test func aScrapAfterTheLastCutJoinsThePieceBeforeIt() {
        // 10.5 s with a ten-second limit: the last half second used to go out as a request of its own.
        let samples = audio(seconds: 10, quietAt: []) + [Int16](repeating: 8_000, count: 50)
        let ranges = SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 10)
        #expect(ranges == [0..<1_050])
        // At 16 kHz, for the case in the review: a tenth of a second over.
        let long = [Int16](repeating: 6_000, count: 16_000 * 10 + 1_600)
        #expect(SpeechChunker.ranges(of: long).count == 1)
    }

    @Test func aTailOfAtLeastOneAndAHalfSecondsStaysItsOwnPiece() {
        #expect(SpeechChunker.minimumTailSeconds == 1.5)
        let enough = audio(seconds: 11, quietAt: []) + [Int16](repeating: 8_000, count: 60)   // 1.6 s over
        #expect(SpeechChunker.ranges(of: enough, sampleRate: 100, maximumSeconds: 10).count == 2)
        let almost = audio(seconds: 11, quietAt: []) + [Int16](repeating: 8_000, count: 40)   // 1.4 s over
        #expect(SpeechChunker.ranges(of: almost, sampleRate: 100, maximumSeconds: 10).count == 1)
    }

    @Test func aWholeStretchShorterThanTheTailIsStillOnePiece() {
        // Nothing to join it to: the whole of what was said is the only thing there is to send.
        let samples = audio(seconds: 1, quietAt: [])
        #expect(SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 10) == [0..<100])
    }

    @Test func aJoinedScrapStillCoversEverythingAndNoPieceIsTooLong() {
        let samples = audio(seconds: 30, quietAt: [9.5...9.7, 19.4...19.6]) + [Int16](repeating: 8_000, count: 60)
        let ranges = SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 10)
        #expect(ranges.first?.lowerBound == 0)
        #expect(ranges.last?.upperBound == samples.count)
        for (previous, next) in zip(ranges, ranges.dropFirst()) { #expect(previous.upperBound == next.lowerBound) }
        // Ten seconds, plus at most the scrap that joined the last piece.
        #expect(ranges.allSatisfy { $0.count <= 1_000 + 150 })
        #expect(ranges.last.map { $0.count >= 150 } == true)
    }

    @Test func theTailLengthCanBeChosen() {
        let samples = audio(seconds: 10, quietAt: []) + [Int16](repeating: 8_000, count: 50)
        #expect(SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 10, minimumTailSeconds: 0.2).count == 2)
        #expect(SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 10, minimumTailSeconds: 0).count == 2)
    }

    @Test func dictationSizedPiecesAreTwentyFiveSeconds() {
        let samples = audio(seconds: 60, quietAt: [23.0...23.5, 47.0...47.5])
        let ranges = SpeechChunker.ranges(of: samples, sampleRate: 100, maximumSeconds: 25)
        #expect(ranges.count == 3)
        #expect(ranges.allSatisfy { $0.count <= 2_500 })
        #expect(ranges[0].upperBound >= 2_300 && ranges[0].upperBound <= 2_350)
    }
}

@Suite("Segment audio")
struct SegmentAudioTests {
    /// A ring at 16 kHz holding `seconds` of a tone at meeting time `start`, with a quiet stretch.
    private func ring(start: TimeInterval = 0, seconds: Int, amplitude: Int16 = 6_000) -> AudioRing {
        var ring = AudioRing(sampleRate: 16_000, seconds: 60)
        ring.append((0..<(seconds * 16_000)).map { $0 % 2 == 0 ? amplitude : -amplitude }, at: start)
        return ring
    }

    @Test func theSegmentIsCutWithAMarginEachSide() throws {
        let ring = ring(seconds: 20)
        let audio = try SegmentAudio.cut(from: ring, start: 5, end: 8).get()
        #expect(audio.pieces.count == 1)
        let expected = 3 + SegmentAudio.leadSeconds + SegmentAudio.tailSeconds
        #expect(abs(audio.seconds - expected) < 0.01)
    }

    @Test func theMarginIsOnlyTakenWhereThereIsAudio() throws {
        let ring = ring(start: 5, seconds: 3)
        // Starts where the ring starts and ends where it ends: no room either side.
        let audio = try SegmentAudio.cut(from: ring, start: 5, end: 8).get()
        #expect(abs(audio.seconds - 3) < 0.01)
    }

    @Test func aLongSegmentIsSplitIntoPiecesOfAtMostTenSeconds() throws {
        let ring = ring(seconds: 40)
        let audio = try SegmentAudio.cut(from: ring, start: 2, end: 27).get()
        #expect(audio.pieces.count == 3)
        #expect(audio.pieces.allSatisfy { Double($0.count) / 16_000 <= SegmentAudio.pieceSeconds })
        #expect(abs(audio.seconds - (25 + SegmentAudio.leadSeconds + SegmentAudio.tailSeconds)) < 0.01)
    }

    @Test func aScrapAfterTheLastCutIsNotSentOnItsOwn() throws {
        // 10.4 s of speech with the margins: used to be 10 s and a request of 0.4 s for the rest.
        let ring = ring(seconds: 20)
        let audio = try SegmentAudio.cut(from: ring, start: 5, end: 5 + 9.85).get()
        #expect(audio.pieces.count == 1)
        #expect(abs(audio.seconds - (9.85 + SegmentAudio.leadSeconds + SegmentAudio.tailSeconds)) < 0.01)
    }

    @Test func aPieceWithNothingInItIsNotSent() throws {
        // Speech, a long hole of digital silence (a muted source), speech again.
        var ring = AudioRing(sampleRate: 16_000, seconds: 60)
        ring.append((0..<(16_000 * 9)).map { $0 % 2 == 0 ? Int16(6_000) : -6_000 }, at: 0)
        ring.appendSilence(seconds: 12, at: 9)
        ring.append((0..<(16_000 * 6)).map { $0 % 2 == 0 ? Int16(6_000) : -6_000 }, at: 21)

        let audio = try SegmentAudio.cut(from: ring, start: 0.5, end: 26.5).get()
        let all = SpeechChunker.ranges(of: [Int16](repeating: 0, count: 16_000 * 27))
        #expect(audio.pieces.count < all.count)
        #expect(audio.pieces.allSatisfy { piece in piece.contains { abs(Int32($0)) > 1_000 } })
    }

    @Test func onlyThePiecesWithSoundAreKept() {
        let loud = [Int16](repeating: 9_000, count: 100)
        let zeros = [Int16](repeating: 0, count: 100)
        let hiss = [Int16](repeating: 2, count: 100)
        #expect(SegmentAudio.audible([zeros, loud, hiss, loud]) == [loud, loud])
        #expect(SegmentAudio.audible([]).isEmpty)
    }

    @Test func aSegmentThatLeftTheRingIsRefusedWhole() {
        var ring = AudioRing(sampleRate: 16_000, seconds: 5)
        ring.append([Int16](repeating: 6_000, count: 16_000 * 12), at: 0)
        #expect(SegmentAudio.cut(from: ring, start: 2, end: 6) == .failure(.unavailable))
    }

    @Test func aSegmentThatEndsAfterTheAudioIsRefused() {
        let ring = ring(seconds: 5)
        #expect(SegmentAudio.cut(from: ring, start: 3, end: 9) == .failure(.unavailable))
    }

    @Test func aFragmentIsTooShortToSend() {
        let ring = ring(seconds: 5)
        #expect(SegmentAudio.cut(from: ring, start: 2, end: 2.2) == .failure(.tooShort))
        #expect(SegmentAudio.cut(from: ring, start: 2, end: 2) == .failure(.unavailable))
    }

    @Test func silenceIsNotSent() {
        // A muted microphone: time passes, nothing is heard.
        var ring = AudioRing(sampleRate: 16_000, seconds: 30)
        ring.appendSilence(seconds: 10, at: 0)
        #expect(SegmentAudio.cut(from: ring, start: 2, end: 6) == .failure(.silent))
        // Barely above digital silence is still silence.
        let hiss = self.ring(seconds: 10, amplitude: 2)
        #expect(SegmentAudio.cut(from: hiss, start: 2, end: 6) == .failure(.silent))
    }
}
