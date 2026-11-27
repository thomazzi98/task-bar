import Foundation
import Testing
@testable import TaskBarCore

@Suite("Meeting clock")
struct MeetingClockTests {
    @Test func convertsTicksWithAOneToOneTimebase() {
        let clock = MeetingClock(startTicks: 5_000, numerator: 1, denominator: 1)
        #expect(clock.seconds(atTicks: 5_000 + 1_500_000_000) == 1.5)
    }

    @Test func convertsTicksWithAnAppleSiliconTimebase() {
        // 24 MHz: 125/3 nanoseconds per tick.
        let start: UInt64 = 900_000_000_000_000
        let clock = MeetingClock(startTicks: start, numerator: 125, denominator: 3)
        #expect(abs(clock.seconds(atTicks: start + 24_000_000) - 1) < 1e-9)
        #expect(abs(clock.seconds(atTicks: start + 24_000_000 * 3600) - 3600) < 1e-6)
    }

    @Test func ticksBeforeTheStartAreSecondZero() {
        let clock = MeetingClock(startTicks: 1_000, numerator: 1, denominator: 1)
        #expect(clock.seconds(atTicks: 999) == 0)
        #expect(clock.seconds(atTicks: 1_000) == 0)
        #expect(clock.seconds(atTicks: 0) == 0)
    }

    @Test func aBrokenTimebaseDoesNotDivideByZero() {
        let clock = MeetingClock(startTicks: 0, numerator: 1, denominator: 0)
        #expect(clock.seconds(atTicks: 2_000_000_000) == 2)
    }

    @Test func aClockStartedNowReadsAboutZero() {
        let clock = MeetingClock.startingNow()
        let elapsed = clock.seconds(atTicks: mach_absolute_time())
        #expect(elapsed >= 0 && elapsed < 5)
    }
}

@Suite("Source timeline")
struct SourceTimelineTests {
    private func timeline(rate: Double = 16_000) -> SourceTimeline {
        var timeline = SourceTimeline(sampleRate: rate)
        timeline.beginEpoch(at: 0)
        return timeline
    }

    @Test func buffersThatFollowEachOtherAreContiguous() {
        var timeline = timeline()
        #expect(timeline.place(captureTime: 0, frames: 1_600) == .contiguous)
        #expect(timeline.place(captureTime: 0.1, frames: 1_600) == .contiguous)
        #expect(timeline.framesFed == 3_200)
        #expect(timeline.nextFrameTime == 0.2)
    }

    @Test func clockWobbleWithinTheToleranceIsIgnored() {
        var timeline = timeline()
        _ = timeline.place(captureTime: 0, frames: 1_600)
        // 0.15 s late is inside the 0.2 s tolerance, and only the real frames are counted.
        #expect(timeline.place(captureTime: 0.1 + 0.15, frames: 1_600) == .contiguous)
        #expect(timeline.framesFed == 3_200)
        // A gap of exactly the tolerance is still contiguous.
        var exact = timeline
        exact.beginEpoch(at: 0)
        _ = exact.place(captureTime: 0, frames: 16_000)
        #expect(exact.place(captureTime: 1.2, frames: 160) == .contiguous)
    }

    @Test func aShortHoleIsFilledWithSilence() {
        var timeline = timeline()
        _ = timeline.place(captureTime: 0, frames: 1_600)
        // The next buffer should have started at 0.1 but starts at 1.1: one second missing.
        #expect(timeline.place(captureTime: 1.1, frames: 1_600) == .padSilence(frames: 16_000))
        #expect(timeline.framesFed == 1_600 + 16_000 + 1_600)
        // And the timeline is back in step: the following buffer is contiguous.
        #expect(timeline.place(captureTime: 1.2, frames: 1_600) == .contiguous)
    }

    @Test func aHoleLongerThanTheLimitStartsANewEpoch() {
        var timeline = timeline()
        _ = timeline.place(captureTime: 0, frames: 1_600)
        #expect(timeline.place(captureTime: 60, frames: 1_600) == .restart)
        #expect(timeline.epochStart == 60)
        #expect(timeline.framesFed == 1_600)
        #expect(timeline.place(captureTime: 60.1, frames: 1_600) == .contiguous)
        #expect(timeline.meetingTime(forAudioTime: 0.5) == 60.5)
    }

    @Test func theLimitItselfStillPadsAndOnePastItRestarts() {
        var atLimit = timeline()
        _ = atLimit.place(captureTime: 0, frames: 16_000)
        // Next frame is due at 1.0; 11.0 is exactly 10 s later.
        #expect(atLimit.place(captureTime: 11.0, frames: 160) == .padSilence(frames: 160_000))

        var past = timeline()
        _ = past.place(captureTime: 0, frames: 16_000)
        #expect(past.place(captureTime: 11.01, frames: 160) == .restart)
    }

    @Test func aBufferThatStartsEarlyIsTreatedAsContiguous() {
        var timeline = timeline()
        _ = timeline.place(captureTime: 0, frames: 16_000)
        #expect(timeline.place(captureTime: 0.2, frames: 1_600) == .contiguous)
        #expect(timeline.framesFed == 17_600)
        #expect(timeline.nextFrameTime > 1.0)
    }

    @Test func theFirstBufferIsPaddedFromTheEpochStart() {
        var timeline = SourceTimeline(sampleRate: 16_000)
        #expect(timeline.place(captureTime: 2, frames: 1_600) == .padSilence(frames: 32_000))
    }

    @Test func aTimelineThatBeginsAtTheFirstBufferNeedsNoPadding() {
        var timeline = SourceTimeline(sampleRate: 48_000)
        timeline.beginEpoch(at: 3.5)
        #expect(timeline.place(captureTime: 3.5, frames: 4_800) == .contiguous)
        #expect(timeline.meetingTime(forAudioTime: 0) == 3.5)
        #expect(timeline.meetingTime(forAudioTime: 12.25) == 15.75)
    }

    @Test func beginningAnEpochResetsTheFramesFed() {
        var timeline = timeline()
        _ = timeline.place(captureTime: 0, frames: 1_600)
        timeline.beginEpoch(at: 100)
        #expect(timeline.framesFed == 0)
        #expect(timeline.epochStart == 100)
    }

    @Test func customToleranceAndLimitAreHonoured() {
        var timeline = SourceTimeline(sampleRate: 1_000, tolerance: 0.5, maximumPadding: 2)
        timeline.beginEpoch(at: 0)
        _ = timeline.place(captureTime: 0, frames: 1_000)
        #expect(timeline.place(captureTime: 1.4, frames: 100) == .contiguous)
        #expect(timeline.place(captureTime: 3.0, frames: 100) == .padSilence(frames: 1_900))
        #expect(timeline.place(captureTime: 9.0, frames: 100) == .restart)
    }
}

@Suite("Audio level")
struct AudioLevelTests {
    private func peak(_ samples: [Float]) -> Float {
        samples.withUnsafeBufferPointer { AudioLevel.peak($0) }
    }

    private func peak(_ samples: [Int16]) -> Float {
        samples.withUnsafeBufferPointer { AudioLevel.peak($0) }
    }

    @Test func peakIsTheLargestAbsoluteSample() {
        #expect(peak([0.1, -0.5, 0.3]) == 0.5)
        #expect(peak([Float]()) == 0)
        #expect(peak([0, 0, 0] as [Float]) == 0)
    }

    @Test func peakIgnoresNaNAndClampsOverloads() {
        #expect(peak([0.2, .nan, 0.4]) == 0.4)
        #expect(peak([1.7, -0.2]) == 1)
    }

    @Test func peakOfSixteenBitSamplesIsScaledToUnity() {
        #expect(peak([1000, -2000, 500] as [Int16]) == Float(2000) / 32768)
        // The most negative sample has no positive counterpart and must not overflow.
        #expect(peak([Int16.min]) == 1)
        #expect(peak([Int16.max]) < 1)
        #expect(peak([Int16]()) == 0)
    }

    @Test func decibelsFollowTwentyLogTen() {
        #expect(AudioLevel.decibels(fromLinear: 1) == 0)
        #expect(abs(AudioLevel.decibels(fromLinear: 0.5) - -6.0206) < 0.001)
        #expect(abs(AudioLevel.decibels(fromLinear: 0.1) - -20) < 0.001)
    }

    @Test func decibelsStopAtTheFloor() {
        #expect(AudioLevel.decibels(fromLinear: 0) == -120)
        #expect(AudioLevel.decibels(fromLinear: -0.5) == -120)
        #expect(AudioLevel.decibels(fromLinear: 1e-9) == -120)
        #expect(AudioLevel.decibels(fromLinear: .nan) == -120)
    }
}

@Suite("Level meter")
struct LevelMeterTests {
    @Test func startsEmptyAndFollowsTheFirstReadingExactly() {
        var meter = LevelMeter()
        #expect(meter.level == 0)
        meter.feed(peak: 1, at: 0)
        #expect(meter.level == 1)
    }

    @Test func louderReadingsAreFollowedQuicklyAndQuietOnesSlowly() {
        var meter = LevelMeter()
        meter.feed(peak: 0.001, at: 0)
        let quiet = meter.level
        meter.feed(peak: 1, at: 0.1)
        // 0.1 s is more than three attack time constants: nearly there.
        #expect(meter.level > 0.9)
        #expect(meter.level > quiet)

        var decaying = meter
        decaying.feed(peak: 0, at: 0.2)
        // A tenth of a second of silence only takes a fraction off a slow decay.
        #expect(decaying.level < meter.level)
        #expect(decaying.level > 0.6)
        decaying.feed(peak: 0, at: 5)
        #expect(decaying.level < 0.01)
    }

    @Test func theDisplayedLevelIsOnADecibelScale() {
        #expect(LevelMeter.displayLevel(forPeak: 1) == 1)
        #expect(LevelMeter.displayLevel(forPeak: 0) == 0)
        // -6 dBFS (half scale) is 90% of a -60...0 dB meter.
        #expect(abs(LevelMeter.displayLevel(forPeak: 0.5) - 0.9) < 0.001)
        #expect(LevelMeter.displayLevel(forPeak: 0.0001) == 0)
        #expect(LevelMeter.displayLevel(forPeak: 4) == 1)
    }

    @Test func barsKeepTheMostRecentReadingsAndPadTheStart() {
        var meter = LevelMeter(barInterval: 0.1)
        meter.feed(peak: 1, at: 0)
        meter.feed(peak: 1, at: 0.04)   // too soon for another bar
        meter.feed(peak: 1, at: 0.1)
        meter.feed(peak: 1, at: 0.2)

        let bars = meter.bars(of: 5)
        #expect(bars.count == 5)
        #expect(Array(bars.prefix(2)) == [0, 0])
        #expect(bars.suffix(3).allSatisfy { $0 > 0.9 })
        #expect(meter.bars(of: 2).count == 2)
        #expect(meter.bars(of: 0).isEmpty)
    }

    @Test func theHistoryIsBounded() {
        var meter = LevelMeter(barInterval: 0.01)
        for index in 0..<1_000 { meter.feed(peak: 0.5, at: Double(index) * 0.01) }
        #expect(meter.bars(of: 500).count == 500)
        // Beyond the capacity the oldest bars are simply empty.
        #expect(meter.bars(of: 500).first == 0)
    }

    @Test func silenceNeedsAFullQuietWindow() {
        var meter = LevelMeter()
        #expect(!meter.isSilent(at: 100))   // nothing fed yet: not "silent", just not running
        meter.feed(peak: 0, at: 0)
        #expect(!meter.isSilent(at: 3, window: 5))
        #expect(meter.isSilent(at: 5, window: 5))
    }

    @Test func soundResetsTheSilenceWindow() {
        var meter = LevelMeter()
        meter.feed(peak: 0, at: 0)
        meter.feed(peak: 0.1, at: 4)    // -20 dBFS: audible
        #expect(!meter.isSilent(at: 8, window: 5))
        #expect(meter.isSilent(at: 9, window: 5))
    }

    @Test func roomNoiseJustAboveTheThresholdIsNotSilence() {
        var meter = LevelMeter()
        let noise = Float(pow(10.0, -65.0 / 20.0))      // -65 dBFS
        let dead = Float(pow(10.0, -80.0 / 20.0))       // -80 dBFS
        meter.feed(peak: dead, at: 0)
        meter.feed(peak: noise, at: 4)
        meter.feed(peak: dead, at: 8)
        // -65 dBFS is above the -70 dBFS threshold, so it counts as sound at t=4...
        #expect(!meter.isSilent(at: 8, window: 5))
        // ...and -80 dBFS never does.
        #expect(meter.isSilent(at: 9, window: 5))
    }
}
