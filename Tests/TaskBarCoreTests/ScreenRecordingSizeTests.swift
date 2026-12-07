import CoreGraphics
import Testing
@testable import TaskBarCore

@Suite("Screen recording: picture size and bitrate")
struct ScreenRecordingSizeTests {
    private func size(_ width: Double, _ height: Double, scale: Double = 2, _ detail: ScreenRecordingOptions.Detail = .sharp) -> RecordingPixelSize {
        RecordingPixelRule.size(points: CGSize(width: width, height: height), scale: scale, detail: detail)
    }

    @Test func sharpTakesEveryPixelOfTheDisplay() {
        #expect(size(1512, 982) == RecordingPixelSize(width: 3024, height: 1964))
    }

    @Test func compactTakesOnePixelPerPoint() {
        #expect(size(1512, 982, .compact) == RecordingPixelSize(width: 1512, height: 982))
    }

    @Test func compactIgnoresTheScaleOfTheDisplay() {
        #expect(size(800, 600, scale: 3, .compact) == size(800, 600, scale: 1, .compact))
    }

    @Test func aDisplayWithoutScalingStaysAtItsPoints() {
        #expect(size(1920, 1080, scale: 1) == RecordingPixelSize(width: 1920, height: 1080))
    }

    @Test func bothSidesAreAlwaysEven() {
        for width in stride(from: 17.0, through: 1_300, by: 37) {
            for height in stride(from: 19.0, through: 900, by: 41) {
                for scale in [1.0, 1.5, 2.0] {
                    let result = size(width, height, scale: scale)
                    #expect(result.width.isMultiple(of: 2) && result.height.isMultiple(of: 2))
                }
            }
        }
    }

    @Test func anOddSizeGoesDownToTheEvenNumberBelow() {
        #expect(size(801, 451, .compact) == RecordingPixelSize(width: 800, height: 450))
    }

    @Test func aFractionalScaleIsRoundedDownNotUp() {
        // 1440 x 900 points at 1.5 is 2160 x 1350: the screen has no more than that.
        #expect(size(1440, 900, scale: 1.5) == RecordingPixelSize(width: 2160, height: 1350))
        #expect(size(1001, 1001, scale: 1.5).width == 1500)
    }

    @Test func theLongEdgeIsCappedAndTheShapeKept() {
        // A 5K display, 5120 x 2880 pixels.
        let result = size(2560, 1440)
        #expect(result == RecordingPixelSize(width: 3840, height: 2160))
        let tall = size(1440, 2560)
        #expect(tall == RecordingPixelSize(width: 2160, height: 3840))
    }

    @Test func aSizeUnderTheCapIsNotTouched() {
        #expect(size(1920, 1080).width == 3840)
        #expect(size(1919, 1080).width == 3838)
    }

    @Test func aTinyRegionStillMakesAPictureAPlayerCanOpen() {
        let result = size(3, 3, scale: 1)
        #expect(min(result.width, result.height) >= RecordingPixelRule.minimumShortEdge)
        #expect(result.width.isMultiple(of: 2) && result.height.isMultiple(of: 2))
    }

    @Test func aThinRegionIsGrownTogetherInBothDirectionsSoItsShapeSurvives() {
        // 4 x 400 points compact: the short edge grows to 16 and the long one with it.
        let result = size(4, 400, scale: 1, .compact)
        #expect(result.width == 16)
        #expect(result.height == 1600)
    }

    @Test func aGrownThinRegionIsStillCapped() {
        let result = size(2, 4_000, scale: 1, .compact)
        #expect(max(result.width, result.height) <= RecordingPixelRule.maximumLongEdge)
        #expect(result.width.isMultiple(of: 2) && result.height.isMultiple(of: 2))
    }

    @Test func nonsenseNeverCrashesAndStillGivesAUsableSize() {
        let empty = size(0, 0)
        let negative = size(-5, 100)
        let infinite = size(.infinity, 100)
        let nan = size(.nan, 100)
        for result in [empty, negative, infinite, nan] {
            #expect(result.width >= 2 && result.height >= 2)
            #expect(result.width.isMultiple(of: 2) && result.height.isMultiple(of: 2))
        }
    }

    @Test func aScaleBelowOneDoesNotShrinkThePicture() {
        #expect(size(1000, 500, scale: 0.5) == size(1000, 500, scale: 1))
    }
}

@Suite("Screen recording: bitrate")
struct ScreenRecordingBitrateTests {
    private let hd = RecordingPixelSize(width: 1920, height: 1080)

    @Test func moreMotionPerSecondCostsMoreBits() {
        let slow = RecordingBitrateRule.bitsPerSecond(size: hd, framesPerSecond: 30, codec: .h264)
        let fast = RecordingBitrateRule.bitsPerSecond(size: hd, framesPerSecond: 60, codec: .h264)
        #expect(fast > slow)
    }

    @Test func morePixelsCostMoreBits() {
        let small = RecordingBitrateRule.bitsPerSecond(size: RecordingPixelSize(width: 1280, height: 720), framesPerSecond: 30, codec: .h264)
        let large = RecordingBitrateRule.bitsPerSecond(size: hd, framesPerSecond: 30, codec: .h264)
        #expect(large > small)
    }

    @Test func hevcNeedsFewerBitsForTheSamePicture() {
        let h264 = RecordingBitrateRule.bitsPerSecond(size: hd, framesPerSecond: 30, codec: .h264)
        let hevc = RecordingBitrateRule.bitsPerSecond(size: hd, framesPerSecond: 30, codec: .hevc)
        #expect(hevc < h264)
    }

    @Test func aTinyWindowStillGetsTheFloor() {
        let rate = RecordingBitrateRule.bitsPerSecond(size: RecordingPixelSize(width: 64, height: 64), framesPerSecond: 30, codec: .hevc)
        #expect(rate == RecordingBitrateRule.minimumBitsPerSecond)
    }

    @Test func aHugePictureIsHeldAtTheCeiling() {
        let rate = RecordingBitrateRule.bitsPerSecond(size: RecordingPixelSize(width: 3840, height: 2160), framesPerSecond: 60, codec: .h264)
        #expect(rate == RecordingBitrateRule.maximumBitsPerSecond)
    }

    @Test func aFrameRateOfZeroIsTakenAsOne() {
        let rate = RecordingBitrateRule.bitsPerSecond(size: hd, framesPerSecond: 0, codec: .h264)
        #expect(rate >= RecordingBitrateRule.minimumBitsPerSecond)
    }
}
