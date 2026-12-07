import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: frame rate, keyframes and free space")
struct ScreenRecordingTuningTests {
    private let size = RecordingPixelSize(width: 3_024, height: 1_964)

    // MARK: Frame rate

    @Test func eachPictureOfAFifteenFramesPerSecondRecordingGetsAboutAThirdMoreThanAtThirty() {
        #expect(abs(RecordingBitrateRule.perFrameFactor(framesPerSecond: 15) - 1.3) < 1e-9)
        #expect(RecordingBitrateRule.perFrameFactor(framesPerSecond: 30) == 1)
        #expect(RecordingBitrateRule.perFrameFactor(framesPerSecond: 60) == 1)
    }

    @Test func theExtraPerPictureBudgetNeverGrowsWithTheFrameRate() {
        var previous = Double.infinity
        for fps in 1...120 {
            let factor = RecordingBitrateRule.perFrameFactor(framesPerSecond: fps)
            #expect(factor <= previous)
            #expect(factor >= 1 && factor <= 1.3)
            previous = factor
        }
    }

    @Test func fifteenFramesAYieldAnAverageBudgetOfAboutTwoThirdsOfThirtyAndStillMoreThanHalf() {
        let fifteen = RecordingBitrateRule.bitsPerSecond(size: size, framesPerSecond: 15, codec: .h264)
        let thirty = RecordingBitrateRule.bitsPerSecond(size: size, framesPerSecond: 30, codec: .h264)
        let ratio = Double(fifteen) / Double(thirty)
        #expect(abs(ratio - 0.65) < 0.01, "got \(ratio)")
        #expect(fifteen < thirty && ratio > 0.5)
    }

    @Test func thePerPictureBudgetAtFifteenIsAThirdAboveThePerPictureBudgetAtThirty() {
        // Small enough for neither bound of the rule to apply.
        let window = RecordingPixelSize(width: 1_920, height: 1_080)
        for codec in ScreenRecordingOptions.Codec.allCases {
            let fifteen = Double(RecordingBitrateRule.bitsPerSecond(size: window, framesPerSecond: 15, codec: codec)) / 15
            let thirty = Double(RecordingBitrateRule.bitsPerSecond(size: window, framesPerSecond: 30, codec: codec)) / 30
            #expect(abs(fifteen / thirty - 1.3) < 0.01)
        }
    }

    @Test func theBudgetAtThirtyAndSixtyIsWhatItWasBeforeTheFifteenOption() {
        for fps in [30, 60] {
            let wanted = Double(size.pixelCount) * Double(fps) * 0.03
            let expected = min(max(Int(wanted.rounded()), RecordingBitrateRule.minimumBitsPerSecond), RecordingBitrateRule.maximumBitsPerSecond)
            #expect(RecordingBitrateRule.bitsPerSecond(size: size, framesPerSecond: fps, codec: .h264) == expected)
        }
    }

    @Test func fifteenIsOneOfTheFrameRatesAPersonCanChoose() {
        #expect(ScreenRecordingPreferences.frameRates.contains(15))
        #expect(ScreenRecordingPreferences.defaultFrameRate == 30)
        #expect(ScreenRecordingPreferences(framesPerSecond: 15).framesPerSecond == 15)
        #expect(ScreenRecordingPreferences(framesPerSecond: 15).options(capturesMicrophone: true, capturesSystemAudio: true).framesPerSecond == 15)
    }

    // MARK: Keyframes

    @Test func aScreenThatDoesNotMoveGoesThirtySecondsBetweenKeyframes() {
        #expect(RecordingKeyframeRule.maximumSeconds == 30)
    }

    @Test func motionStillGetsAKeyframeEveryTenSecondsWorthOfFrames() {
        #expect(RecordingKeyframeRule.maximumFrames(framesPerSecond: 30) == 300)
        #expect(RecordingKeyframeRule.maximumFrames(framesPerSecond: 60) == 600)
        #expect(RecordingKeyframeRule.maximumFrames(framesPerSecond: 15) == 150)
    }

    @Test func theFrameCapIsAlwaysAFractionOfTheTimeLimitSoMotionIsNeverStretched() {
        for fps in [1, 15, 30, 60, 120] {
            let seconds = Double(RecordingKeyframeRule.maximumFrames(framesPerSecond: fps)) / Double(fps)
            #expect(seconds <= RecordingKeyframeRule.maximumSeconds / 3 + 1e-9)
        }
        // A rate that cannot be right still gives a usable cap.
        #expect(RecordingKeyframeRule.maximumFrames(framesPerSecond: 0) >= 1)
        #expect(RecordingKeyframeRule.maximumFrames(framesPerSecond: -5) >= 1)
    }

    @Test func theKeyframeSummaryCountsThemAndFindsTheLongestGap() {
        let keyframes = VideoKeyframes(times: [0, 10, 40.5, 20])
        #expect(keyframes.count == 4)
        #expect(keyframes.first == 0)
        #expect(keyframes.last == 40.5)
        #expect(keyframes.longestGap == 20.5)
    }

    @Test func oneKeyframeHasNoGapAndNoneHasNothing() {
        #expect(VideoKeyframes(times: [0]).longestGap == nil)
        #expect(VideoKeyframes(times: [0]).count == 1)
        let none = VideoKeyframes(times: [])
        #expect(none.count == 0 && none.first == nil && none.last == nil && none.longestGap == nil)
    }

    @Test func timesThatAreNotNumbersAreIgnored() {
        let keyframes = VideoKeyframes(times: [.nan, 0, .infinity, 5])
        #expect(keyframes.count == 2)
        #expect(keyframes.longestGap == 5)
    }

    // MARK: Free space

    @Test func aRecordingUsesTheSpaceThatCanBeMadeForIt() {
        let nearlyFull = RecordingDiskGuard.Availability(forImportantUsage: 40_000_000_000, plain: 800_000_000)
        #expect(nearlyFull.usable == 40_000_000_000)
        #expect(RecordingDiskGuard.canStart(availableBytes: nearlyFull.usable ?? 0))
        #expect(!RecordingDiskGuard.canStart(availableBytes: nearlyFull.plain ?? 0), "the plain figure alone would have refused")
    }

    @Test func theOtherFigureIsUsedWhenOneIsMissingOrZero() {
        #expect(RecordingDiskGuard.Availability(forImportantUsage: nil, plain: 5_000).usable == 5_000)
        #expect(RecordingDiskGuard.Availability(forImportantUsage: 0, plain: 5_000).usable == 5_000)
        #expect(RecordingDiskGuard.Availability(forImportantUsage: 9_000, plain: nil).usable == 9_000)
        #expect(RecordingDiskGuard.Availability(forImportantUsage: nil, plain: nil).usable == nil)
        #expect(RecordingDiskGuard.Availability(forImportantUsage: 0, plain: 0).usable == 0)
    }

    @Test func aVolumeThatCanBeReadReportsBothFigures() {
        let availability = RecordingDiskGuard.availability(at: FileManager.default.temporaryDirectory)
        #expect((availability.plain ?? 0) > 0)
        #expect((availability.usable ?? 0) > 0)
        #expect((availability.usable ?? 0) >= (availability.plain ?? 0) || availability.forImportantUsage == nil)
    }

    @Test func aFolderThatIsNotThereReportsNothingKnown() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-folder-\(UUID().uuidString)")
        #expect(RecordingDiskGuard.availability(at: missing).usable == nil)
    }
}
