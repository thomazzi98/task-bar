import Foundation
import Testing
@testable import TaskBarCore

@Suite("Audio ring")
struct AudioRingTests {
    /// A ring at 100 samples a second, so a test reads in whole numbers.
    private func ring(seconds: TimeInterval = 10) -> AudioRing {
        AudioRing(sampleRate: 100, seconds: seconds)
    }

    private func ramp(_ count: Int, from first: Int = 0) -> [Int16] {
        (0..<count).map { Int16($0 + first) }
    }

    @Test func audioIsCutOutByItsMeetingTime() throws {
        var ring = ring()
        ring.append(ramp(300), at: 5)   // 5.00 ... 8.00
        let slice = try #require(ring.slice(from: 6, to: 7))
        #expect(slice == ramp(100, from: 100))
        #expect(ring.startTime == 5)
        #expect(ring.endTime == 8)
    }

    @Test func contiguousChunksJoinWithoutAGap() throws {
        var ring = ring()
        ring.append(ramp(100), at: 0)
        ring.append(ramp(100, from: 100), at: 1)
        ring.append(ramp(100, from: 200), at: 2.01)   // a few milliseconds of clock wobble
        #expect(ring.sampleCount == 300)
        #expect(try #require(ring.slice(from: 0, to: 3)) == ramp(300))
    }

    @Test func aHoleIsFilledWithSilenceSoTimesStayTrue() throws {
        var ring = ring()
        ring.append(ramp(100, from: 1), at: 0)
        ring.append(ramp(100, from: 1), at: 3)          // 2 s of nothing arrived
        #expect(ring.sampleCount == 400)
        let hole = try #require(ring.slice(from: 1, to: 3))
        #expect(hole.allSatisfy { $0 == 0 })
        #expect(try #require(ring.slice(from: 3, to: 4)) == ramp(100, from: 1))
    }

    @Test func aHoleAsLongAsTheRingStartsItAgain() throws {
        var ring = ring(seconds: 5)
        ring.append(ramp(100), at: 0)
        ring.append(ramp(50), at: 60)
        #expect(ring.sampleCount == 50)
        #expect(ring.startTime == 60)
        #expect(ring.slice(from: 0, to: 1) == nil)
    }

    @Test func whatFallsOffTheFrontIsRefusedNotShortened() throws {
        var ring = ring(seconds: 5)    // 500 samples
        for second in 0..<8 { ring.append(ramp(100, from: second * 100), at: TimeInterval(second)) }
        #expect(ring.sampleCount == 500)
        #expect(ring.startTime == 3)
        #expect(ring.slice(from: 2, to: 4) == nil)
        #expect(try #require(ring.slice(from: 3, to: 4)) == ramp(100, from: 300))
        #expect(try #require(ring.slice(from: 7, to: 8)) == ramp(100, from: 700))
    }

    @Test func audioThatHasNotArrivedIsRefused() {
        var ring = ring()
        ring.append(ramp(100), at: 0)
        #expect(ring.slice(from: 0.5, to: 2) == nil)
        #expect(ring.slice(from: 2, to: 3) == nil)
        #expect(ring.slice(from: 1, to: 1) == nil)
        #expect(ring.slice(from: 0.8, to: 0.5) == nil)
    }

    @Test func aFewMillisecondsPastTheEndsAreTrimmed() throws {
        var ring = ring()
        ring.append(ramp(100), at: 10)
        let slice = try #require(ring.slice(from: 9.97, to: 11.03))
        #expect(slice == ramp(100))
    }

    @Test func anEmptyRingHoldsNothing() {
        let ring = ring()
        #expect(ring.sampleCount == 0)
        #expect(ring.slice(from: 0, to: 1) == nil)
    }

    @Test func aChunkLongerThanTheRingKeepsItsEnd() throws {
        var ring = ring(seconds: 2)    // 200 samples
        ring.append(ramp(500), at: 0)
        #expect(ring.sampleCount == 200)
        #expect(ring.endTime == 5)
        #expect(try #require(ring.slice(from: 4, to: 5)) == ramp(100, from: 400))
    }

    @Test func silenceTakesItsTimeButKeepsNoSound() throws {
        var ring = ring()
        ring.append(ramp(100, from: 1), at: 0)
        ring.appendSilence(seconds: 2, at: 1)
        ring.append(ramp(100, from: 1), at: 3)
        let muted = try #require(ring.slice(from: 1, to: 3))
        #expect(muted.count == 200)
        #expect(muted.allSatisfy { $0 == 0 })
    }

    @Test func clearingEmptiesIt() {
        var ring = ring()
        ring.append(ramp(100), at: 0)
        ring.clear()
        #expect(ring.sampleCount == 0)
        #expect(ring.slice(from: 0, to: 1) == nil)
    }

    @Test func byDefaultItHoldsFortySecondsOfSixteenKilohertzAudio() {
        // 640,000 samples of two bytes: the only copy of the audio the app keeps, in memory.
        let ring = AudioRing()
        #expect(ring.capacity == 40 * 16_000)
        #expect(ring.sampleRate == 16_000)
    }
}
