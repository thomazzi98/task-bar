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
