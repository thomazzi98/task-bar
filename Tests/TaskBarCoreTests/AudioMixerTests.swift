import Foundation
import Testing
@testable import TaskBarCore

@Suite("Audio mixer")
struct AudioMixerTests {
    private let start = 1_000.0
    private let rate = 48_000

    /// The capture time of a frame of the track.
    private func at(_ frame: Int) -> TimeInterval { start + Double(frame) / Double(rate) }

    /// `frames` frames of a steady level, both channels.
    private func steady(_ value: Float, frames: Int) -> [Float] {
        [Float](repeating: value, count: frames * 2)
    }

    /// Frame `n` (counting from 1) has the value n/2000 in both channels, so a test can tell
    /// which frames survived, and none of them is loud enough for the limiter to touch.
    private func counting(frames: Int) -> [Float] {
        var samples: [Float] = []
        samples.reserveCapacity(frames * 2)
        for frame in 1...frames {
            let value = Float(frame) / 2_000
            samples.append(value)
            samples.append(value)
        }
        return samples
    }

    private func makeMixer(tolerance: TimeInterval = 0.03) -> AudioMixer {
        AudioMixer(startTime: start, tolerance: tolerance)
    }

    /// The left channel of a drained stretch.
    private func left(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
    }

    // MARK: Placing

    @Test func aBufferLandsWhereItsTimestampSays() {
        var mixer = makeMixer()
        mixer.add(steady(0.25, frames: 480), from: .system, at: at(24_000))
        let track = left(mixer.drain(upTo: at(48_000)))

        #expect(track.count == 48_000)
        #expect(track[..<24_000].allSatisfy { $0 == 0 })
        #expect(track[24_000..<24_480].allSatisfy { $0 == 0.25 })
        #expect(track[24_480...].allSatisfy { $0 == 0 })
    }

    @Test func bothChannelsAreKeptApart() {
        var mixer = makeMixer()
        mixer.add([0.1, 0.9, 0.2, 0.8], from: .system, at: at(0))
        let track = mixer.drain(upTo: at(2))
        #expect(track == [0.1, 0.9, 0.2, 0.8])
    }

    @Test func buffersThatFollowEachOtherMakeOneContinuousStretch() {
        var mixer = makeMixer()
        for index in 0..<10 {
            mixer.add(steady(0.5, frames: 480), from: .microphone, at: at(index * 480))
        }
        let track = left(mixer.drain(upTo: at(4_800)))
        #expect(track.count == 4_800)
        #expect(track.allSatisfy { $0 == 0.5 })
        #expect(mixer.counters[.microphone]?.jumps == 0)
    }

    @Test func jitterInsideTheToleranceStaysContiguous() {
        var mixer = makeMixer()
        mixer.add(steady(0.5, frames: 480), from: .system, at: at(0))
        // The second buffer claims to start 4 ms late, and the third 3 ms early: clock wobble.
        mixer.add(steady(0.5, frames: 480), from: .system, at: at(480 + 192))
        mixer.add(steady(0.5, frames: 480), from: .system, at: at(960 - 144))
        let track = left(mixer.drain(upTo: at(1_440)))

        #expect(track.count == 1_440)
        #expect(track.allSatisfy { $0 == 0.5 }, "no hole and no overlap for jitter")
        #expect(mixer.counters[.system]?.jumps == 0)
    }

    @Test func aRealGapStaysAGap() {
        var mixer = makeMixer()
        mixer.add(steady(0.5, frames: 480), from: .system, at: at(0))
        // The next buffer starts 100 ms after the first one ended.
        mixer.add(steady(0.5, frames: 480), from: .system, at: at(480 + 4_800))
        let track = left(mixer.drain(upTo: at(480 + 4_800 + 480)))

        #expect(track[..<480].allSatisfy { $0 == 0.5 })
        #expect(track[480..<(480 + 4_800)].allSatisfy { $0 == 0 }, "silence fills the gap")
        #expect(track[(480 + 4_800)...].allSatisfy { $0 == 0.5 })
        #expect(mixer.counters[.system]?.jumps == 1)
    }

    @Test func aGapJustOverTheToleranceIsAGapAndJustUnderIsNot() {
        var over = makeMixer(tolerance: 0.01)
        over.add(steady(0.5, frames: 480), from: .system, at: at(0))
        over.add(steady(0.5, frames: 480), from: .system, at: at(480 + 481))
        #expect(over.counters[.system]?.jumps == 1)

        var under = makeMixer(tolerance: 0.01)
        under.add(steady(0.5, frames: 480), from: .system, at: at(0))
        under.add(steady(0.5, frames: 480), from: .system, at: at(480 + 479))
        #expect(under.counters[.system]?.jumps == 0)
    }

    @Test func aSourceAfterAJumpIsContiguousAgainFromTheNewPlace() {
        var mixer = makeMixer()
        mixer.add(steady(0.5, frames: 480), from: .system, at: at(0))
        mixer.add(steady(0.5, frames: 480), from: .system, at: at(10_000))
        mixer.add(steady(0.5, frames: 480), from: .system, at: at(10_480))
        #expect(mixer.counters[.system]?.jumps == 1)
        let track = left(mixer.drain(upTo: at(10_960)))
        #expect(track[10_000..<10_960].allSatisfy { $0 == 0.5 })
    }

    @Test func aSourceThatRevisitsATimeReplacesItInsteadOfAddingToIt() {
        var mixer = makeMixer()
        mixer.add(steady(0.2, frames: 480), from: .system, at: at(0))
        mixer.add(steady(0.2, frames: 480), from: .system, at: at(48_000))
        // Back to the start, far outside the tolerance: the same stretch of time again.
        mixer.add(steady(0.3, frames: 480), from: .system, at: at(0))
        let track = left(mixer.drain(upTo: at(480)))
        #expect(track.allSatisfy { $0 == 0.3 }, "replaced, not 0.5")
    }

    // MARK: Late and early

    @Test func samplesForATimeAlreadyWrittenAreDroppedAndCounted() {
        var mixer = makeMixer()
        _ = mixer.drain(upTo: at(24_000))
        mixer.add(steady(0.5, frames: 480), from: .microphone, at: at(23_520))

        #expect(mixer.counters[.microphone]?.framesLate == 480)
        #expect(left(mixer.drain(upTo: at(25_000))).allSatisfy { $0 == 0 })
    }

    @Test func aBufferThatStraddlesTheWrittenEdgeKeepsItsLateEndAndLosesItsEarlyStart() {
        var mixer = makeMixer()
        _ = mixer.drain(upTo: at(24_000))
        mixer.add(counting(frames: 960), from: .microphone, at: at(23_520))

        #expect(mixer.counters[.microphone]?.framesLate == 480)
        let track = left(mixer.drain(upTo: at(24_480)))
        #expect(track.count == 480)
        #expect(track.first == Float(481) / 2_000, "the first frame that was not late")
        #expect(track.last == Float(960) / 2_000)
    }

    @Test func framesBeforeTheStartOfTheTrackAreTrimmedAndCountedApart() {
        var mixer = makeMixer()
        mixer.add(counting(frames: 480), from: .system, at: at(-240))
        #expect(mixer.counters[.system]?.framesBeforeStart == 240)
        #expect(mixer.counters[.system]?.framesLate == 0)

        let track = left(mixer.drain(upTo: at(240)))
        #expect(track.first == Float(241) / 2_000)
        #expect(track.last == Float(480) / 2_000)
    }

    @Test func aBufferWhollyBeforeTheStartIsDropped() {
        var mixer = makeMixer()
        mixer.add(steady(0.5, frames: 480), from: .system, at: at(-1_000))
        #expect(mixer.counters[.system]?.framesBeforeStart == 480)
        #expect(left(mixer.drain(upTo: at(1_000))).allSatisfy { $0 == 0 })
    }

    @Test func aBufferAbsurdlyFarAheadIsRefusedAndDoesNotGrowMemory() {
        var mixer = makeMixer()
        mixer.add(steady(0.5, frames: 480), from: .microphone, at: at(rate * 3_600))
        #expect(mixer.counters[.microphone]?.framesRejected == 480)
        // And the track still goes on as before.
        #expect(mixer.drain(upTo: at(480)).count == 960)
    }

    @Test func aTimestampThatIsNotANumberIsIgnored() {
        var mixer = makeMixer()
        mixer.add(steady(0.5, frames: 480), from: .system, at: .nan)
        mixer.add(steady(0.5, frames: 480), from: .system, at: .infinity)
        #expect(mixer.counters[.system]?.framesReceived == 0)
        #expect(mixer.drain(upTo: .nan).isEmpty)
    }

    @Test func aTimestampThatIsFiniteButAbsurdDoesNotTrapTheConversionToFrames() {
        var mixer = makeMixer()
        for absurd in [1e300, -1e300, Double.greatestFiniteMagnitude, -Double.greatestFiniteMagnitude, 1e19, -1e19] {
            mixer.add(steady(0.5, frames: 480), from: .system, at: absurd)
        }
        let counters = mixer.counters[.system]
        #expect(counters?.framesReceived == 6 * 480)
        // Far ahead is refused, far behind falls before the start of the track: neither is placed.
        #expect(counters?.framesRejected == 3 * 480)
        #expect(counters?.framesBeforeStart == 3 * 480)
        #expect(left(mixer.drain(upTo: at(480))).allSatisfy { $0 == 0 }, "and the track is untouched")
    }

    @Test func aDrainTimeThatIsFiniteButAbsurdIsIgnoredInsteadOfTrapping() {
        var mixer = makeMixer()
        mixer.add(steady(0.5, frames: 480), from: .system, at: at(0))
        #expect(mixer.drain(upTo: 1e300).isEmpty)
        #expect(mixer.drain(upTo: -1e300).isEmpty)
        #expect(mixer.framesWritten == 0)
        #expect(mixer.drain(upTo: at(480)).count == 960, "the mixer is still usable")
    }

    @Test func halfAFrameAtTheEndOfABufferIsIgnored() {
        var mixer = makeMixer()
        mixer.add(steady(0.5, frames: 480) + [0.9], from: .system, at: at(0))
        #expect(mixer.counters[.system]?.framesReceived == 480)
        #expect(left(mixer.drain(upTo: at(481)))[480] == 0)
    }

    // MARK: Summing and limiting

    @Test func twoSourcesAreSummed() {
        var mixer = makeMixer()
        mixer.add(steady(0.25, frames: 480), from: .system, at: at(0))
        mixer.add(steady(0.125, frames: 480), from: .microphone, at: at(0))
        let track = left(mixer.drain(upTo: at(480)))
        #expect(track.allSatisfy { $0 == 0.375 })
    }

    @Test func aSourceThatStartsLaterLeavesTheEarlierOneAlone() {
        // The microphone engine takes half a second to start: its lane is silent until then.
        var mixer = makeMixer()
        mixer.add(steady(0.25, frames: 24_480), from: .system, at: at(0))
        mixer.add(steady(0.125, frames: 480), from: .microphone, at: at(24_000))
        let track = left(mixer.drain(upTo: at(24_480)))
        #expect(track[..<24_000].allSatisfy { $0 == 0.25 })
        #expect(track[24_000...].allSatisfy { $0 == 0.375 })
    }

    @Test func aSumOverFullScaleStaysInsideOneWithoutWrapping() {
        var mixer = makeMixer()
        mixer.add(steady(0.9, frames: 480), from: .system, at: at(0))
        mixer.add(steady(0.9, frames: 480), from: .microphone, at: at(0))
        let positive = left(mixer.drain(upTo: at(480)))
        #expect(positive.allSatisfy { $0 > 0.9 && $0 <= 1 })

        mixer.add(steady(-0.9, frames: 480), from: .system, at: at(480))
        mixer.add(steady(-0.9, frames: 480), from: .microphone, at: at(480))
        let negative = left(mixer.drain(upTo: at(960)))
        #expect(negative.allSatisfy { $0 < -0.9 && $0 >= -1 })
        #expect(mixer.mixedPeak <= 1)
    }

    @Test func theLimiterLeavesQuietSoundUntouchedAndNeverExceedsFullScale() {
        #expect(AudioMixer.limit(0) == 0)
        #expect(AudioMixer.limit(0.5) == 0.5)
        #expect(AudioMixer.limit(-0.9) == -0.9)
        for value in [1.0, 1.5, 4, 100, 1e9] as [Float] {
            #expect(AudioMixer.limit(value) <= 1)
            #expect(AudioMixer.limit(-value) >= -1)
            #expect(AudioMixer.limit(-value) == -AudioMixer.limit(value))
        }
    }

    @Test func theLimiterNeverMakesALouderInputQuieter() {
        var previous: Float = 0
        for step in 0...400 {
            let value = Float(step) / 100
            let limited = AudioMixer.limit(value)
            #expect(limited >= previous)
            previous = limited
        }
    }

    @Test func aCorruptSampleBecomesSilenceInsteadOfPoisoningTheTrack() {
        #expect(AudioMixer.limit(.nan) == 0)
        #expect(AudioMixer.limit(.infinity) == 0)
        var mixer = makeMixer()
        mixer.add([.nan, .nan], from: .microphone, at: at(0))
        mixer.add(steady(0.25, frames: 2), from: .system, at: at(0))
        let track = mixer.drain(upTo: at(2))
        #expect(track.allSatisfy { $0.isFinite })
        #expect(mixer.mixedPeak <= 1)
    }

    // MARK: Draining

    @Test func aSilentMixerStillAdvancesTheTrackWithTheClock() {
        var mixer = makeMixer()
        let track = mixer.drain(upTo: start + 5)
        #expect(track.count == 5 * rate * 2)
        #expect(track.allSatisfy { $0 == 0 })
        #expect(mixer.framesWritten == 5 * rate)
        #expect(mixer.duration == 5)
        #expect(mixer.writtenUntil == start + 5)
    }

    @Test func aSourceThatNeverSpeaksDoesNotStopTheOtherFromBeingHeard() {
        var mixer = makeMixer()
        mixer.add(steady(0.5, frames: 4_800), from: .system, at: at(0))
        let track = left(mixer.drain(upTo: at(9_600)))
        #expect(track.count == 9_600)
        #expect(track[..<4_800].allSatisfy { $0 == 0.5 })
        #expect(track[4_800...].allSatisfy { $0 == 0 })
        #expect(mixer.counters[.microphone]?.framesReceived == 0)
    }

    @Test func drainingTwiceToTheSameTimeGivesNothingTheSecondTime() {
        var mixer = makeMixer()
        #expect(mixer.drain(upTo: at(480)).count == 960)
        #expect(mixer.drain(upTo: at(480)).isEmpty)
        #expect(mixer.drain(upTo: at(100)).isEmpty, "never backwards")
        #expect(mixer.framesWritten == 480)
    }

    @Test func drainingInStepsGivesTheSamePicturesAsDrainingOnce() {
        func place(into mixer: inout AudioMixer) {
            // A system source in 20 ms buffers with a gap, and a microphone in 10.67 ms buffers
            // that starts late, overlapping in time with it.
            for index in 0..<60 where index != 20 && index != 21 {
                var buffer = counting(frames: 960)
                for position in buffer.indices { buffer[position] += Float(index) }
                mixer.add(buffer, from: .system, at: at(index * 960))
            }
            for index in 0..<100 {
                mixer.add(steady(0.0625 * Float(index % 5), frames: 512), from: .microphone, at: at(20_000 + index * 512))
            }
        }
        var once = makeMixer()
        place(into: &once)
        let whole = once.drain(upTo: at(60_000))

        var steps = makeMixer()
        place(into: &steps)
        var pieces: [Float] = []
        for boundary in [1, 777, 4_800, 4_801, 19_999, 20_000, 33_333, 59_999, 60_000] {
            pieces += steps.drain(upTo: at(boundary))
        }
        #expect(pieces == whole)
        #expect(steps.framesWritten == once.framesWritten)
    }

    @Test func drainingAsBuffersArriveGivesTheSameTrackAsHavingThemAllFirst() {
        var arriving = makeMixer()
        var pieces: [Float] = []
        for index in 0..<50 {
            arriving.add(steady(Float(index % 7) / 10, frames: 960), from: .system, at: at(index * 960))
            // The clock is a little behind the newest buffer, as the real latency makes it.
            pieces += arriving.drain(upTo: at(max(index * 960 - 480, 0)))
        }
        pieces += arriving.drain(upTo: at(50 * 960))

        var upfront = makeMixer()
        for index in 0..<50 {
            upfront.add(steady(Float(index % 7) / 10, frames: 960), from: .system, at: at(index * 960))
        }
        #expect(pieces == upfront.drain(upTo: at(50 * 960)))
        #expect(arriving.counters[.system]?.framesLate == 0)
    }

    @Test func drainingAfterEveryBufferHandsOutExactlyWhatWasPlaced() {
        var mixer = makeMixer()
        for index in 0..<300 {
            mixer.add(steady(0.1, frames: 960), from: .system, at: at(index * 960))
            _ = mixer.drain(upTo: at(index * 960))
        }
        // Everything that was added has been handed out but the last buffer.
        #expect(mixer.framesWritten == 299 * 960)
        let rest = mixer.drain(upTo: at(300 * 960))
        #expect(rest.count == 960 * 2)
    }

    // MARK: Counters

    @Test func eachSourceKeepsItsOwnCountersAndPeak() {
        var mixer = makeMixer()
        mixer.add([0.1, -0.4, 0.2, 0.3], from: .system, at: at(0))
        mixer.add([0.05, 0.05], from: .microphone, at: at(0))
        #expect(mixer.counters[.system]?.framesReceived == 2)
        #expect(mixer.counters[.system]?.peak == 0.4)
        #expect(mixer.counters[.microphone]?.framesReceived == 1)
        #expect(mixer.counters[.microphone]?.peak == 0.05)
    }

    @Test func theMixedPeakIsTheLoudestSampleHandedOut() {
        var mixer = makeMixer()
        mixer.add([0.1, 0.1, 0.6, 0.2, 0.3, 0.3], from: .system, at: at(0))
        _ = mixer.drain(upTo: at(3))
        #expect(mixer.mixedPeak == 0.6)
    }
}
