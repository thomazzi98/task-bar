import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

/// A grid of one colour, with rectangles of another painted on it.
private func grid(
    width: Int,
    height: Int,
    background: [UInt8] = [40, 40, 40, 255],
    painting rectangles: [(PixelRect, [UInt8])] = []
) -> PixelGrid {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for row in 0..<height {
        for column in 0..<width {
            var color = background
            for (rectangle, paint) in rectangles
            where column >= rectangle.x && column < rectangle.x + rectangle.width
                && row >= rectangle.y && row < rectangle.y + rectangle.height {
                color = paint
            }
            let offset = (row * width + column) * 4
            bytes.replaceSubrange(offset..<(offset + 4), with: color)
        }
    }
    guard let grid = PixelGrid(width: width, height: height, bytes: bytes) else { fatalError("bad test grid") }
    return grid
}

@Suite("Pixel comparison")
struct PixelComparisonTests {
    private let panel = PixelRect(x: 20, y: 10, width: 40, height: 30)

    @Test func identicalImagesHaveNoChange() throws {
        let image = grid(width: 100, height: 60)
        #expect(PixelComparison.changedFraction(between: image, and: image, inside: panel) == 0)
        #expect(PixelComparison.changedFraction(between: image, and: image, outside: panel) == 0)
    }

    @Test func aRegionThatIsFullyPaintedIsFullyChanged() throws {
        let plain = grid(width: 100, height: 60)
        let withPanel = grid(width: 100, height: 60, painting: [(panel, [200, 200, 200, 255])])
        #expect(PixelComparison.changedFraction(between: plain, and: withPanel, inside: panel) == 1)
        // Nothing outside the panel was touched.
        #expect(PixelComparison.changedFraction(between: plain, and: withPanel, outside: panel) == 0)
    }

    @Test func halfOfARegionChangedIsHalf() throws {
        let plain = grid(width: 100, height: 60)
        let half = PixelRect(x: 20, y: 10, width: 20, height: 30)
        let changed = grid(width: 100, height: 60, painting: [(half, [255, 0, 0, 255])])
        let fraction = try #require(PixelComparison.changedFraction(between: plain, and: changed, inside: panel))
        #expect(fraction == 0.5)
    }

    @Test func differencesWithinTheToleranceAreNotChanges() throws {
        let plain = grid(width: 50, height: 50)
        let nearly = grid(width: 50, height: 50, background: [44, 40, 46, 255])
        let all = PixelRect(x: 0, y: 0, width: 50, height: 50)
        #expect(PixelComparison.changedFraction(between: plain, and: nearly, inside: all, tolerance: 6) == 0)
        #expect(PixelComparison.changedFraction(between: plain, and: nearly, inside: all, tolerance: 5) == 1)
    }

    @Test func theFourthByteOfAPixelIsIgnored() throws {
        let plain = grid(width: 20, height: 20, background: [10, 20, 30, 255])
        let other = grid(width: 20, height: 20, background: [10, 20, 30, 0])
        let all = PixelRect(x: 0, y: 0, width: 20, height: 20)
        #expect(PixelComparison.changedFraction(between: plain, and: other, inside: all) == 0)
    }

    @Test func aChangeOutsideTheRegionIsTheBackgroundNoise() throws {
        let plain = grid(width: 100, height: 60)
        let banner = PixelRect(x: 0, y: 0, width: 100, height: 6)
        let noisy = grid(width: 100, height: 60, painting: [(banner, [255, 255, 255, 255])])
        let background = try #require(PixelComparison.changedFraction(between: plain, and: noisy, outside: panel, step: 1))
        // The banner is 6 rows of 60, and the panel is in none of them.
        #expect(abs(background - (600.0 / (6000.0 - 1200.0))) < 0.0001)
        #expect(PixelComparison.changedFraction(between: plain, and: noisy, inside: panel) == 0)
    }

    @Test func imagesOfDifferentSizesCannotBeCompared() {
        let small = grid(width: 10, height: 10)
        let large = grid(width: 20, height: 10)
        #expect(PixelComparison.changedFraction(between: small, and: large, inside: PixelRect(x: 0, y: 0, width: 5, height: 5)) == nil)
        #expect(PixelComparison.changedFraction(between: small, and: large, outside: PixelRect(x: 0, y: 0, width: 5, height: 5)) == nil)
    }

    @Test func aRegionOutsideTheImageHasNothingToCompare() {
        let image = grid(width: 10, height: 10)
        #expect(PixelComparison.changedFraction(between: image, and: image, inside: PixelRect(x: 50, y: 50, width: 5, height: 5)) == nil)
        #expect(PixelComparison.changedFraction(between: image, and: image, inside: PixelRect(x: 0, y: 0, width: 0, height: 5)) == nil)
    }

    @Test func aRegionPartlyOutsideIsCutToTheImage() throws {
        let plain = grid(width: 10, height: 10)
        let changed = grid(width: 10, height: 10, painting: [(PixelRect(x: 5, y: 0, width: 5, height: 10), [255, 255, 255, 255])])
        let fraction = try #require(PixelComparison.changedFraction(between: plain, and: changed, inside: PixelRect(x: 5, y: 0, width: 20, height: 10)))
        #expect(fraction == 1)
    }

    @Test func aGridMustHoldExactlyItsPixels() {
        #expect(PixelGrid(width: 2, height: 2, bytes: [UInt8](repeating: 0, count: 16)) != nil)
        #expect(PixelGrid(width: 2, height: 2, bytes: [UInt8](repeating: 0, count: 15)) == nil)
        #expect(PixelGrid(width: 0, height: 2, bytes: []) == nil)
    }

    @Test func aRectangleIsCutToAnImageAndGrows() {
        let rectangle = PixelRect(x: -10, y: 5, width: 50, height: 100)
        #expect(rectangle.clamped(toWidth: 100, height: 60) == PixelRect(x: 0, y: 5, width: 40, height: 55))
        #expect(PixelRect(x: 200, y: 0, width: 10, height: 10).clamped(toWidth: 100, height: 60).isEmpty)
        #expect(PixelRect(x: 10, y: 10, width: 20, height: 20).expanded(by: 4) == PixelRect(x: 6, y: 6, width: 28, height: 28))
    }
}

@Suite("Capture geometry")
struct CaptureGeometryTests {
    /// A 1440 x 900 display, to the left of which sits another one.
    private let display = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func theTopOfTheScreenIsTheTopOfTheCapture() {
        // 400 x 480, hanging 10 points under the top edge: AppKit y is measured from the bottom.
        let window = CGRect(x: 520, y: 900 - 10 - 480, width: 400, height: 480)
        let rect = CaptureGeometry.pixelRect(windowFrame: window, displayFrame: display, imageWidth: 1440, imageHeight: 900)
        #expect(rect == PixelRect(x: 520, y: 10, width: 400, height: 480))
    }

    @Test func aRetinaCaptureScalesTheRectangle() {
        let window = CGRect(x: 100, y: 700, width: 200, height: 100)
        let rect = CaptureGeometry.pixelRect(windowFrame: window, displayFrame: display, imageWidth: 2880, imageHeight: 1800)
        #expect(rect == PixelRect(x: 200, y: 200, width: 400, height: 200))
    }

    @Test func aDisplayNotAtTheOriginIsMeasuredFromItsOwnCorner() {
        let external = CGRect(x: 1440, y: -200, width: 2560, height: 1440)
        let window = CGRect(x: 1440 + 100, y: 1240 - 50 - 300, width: 400, height: 300)
        let rect = CaptureGeometry.pixelRect(windowFrame: window, displayFrame: external, imageWidth: 2560, imageHeight: 1440)
        #expect(rect == PixelRect(x: 100, y: 50, width: 400, height: 300))
    }

    @Test func aRectangleBecomesFractionsOfTheImage() {
        let unit = CaptureGeometry.unitRect(PixelRect(x: 720, y: 90, width: 360, height: 450), imageWidth: 1440, imageHeight: 900)
        #expect(unit == CGRect(x: 0.5, y: 0.1, width: 0.25, height: 0.5))
        #expect(CaptureGeometry.unitRect(PixelRect(x: 1, y: 1, width: 1, height: 1), imageWidth: 0, imageHeight: 0) == .zero)
    }
}

@Suite("Share check verdict")
struct ShareCheckTests {
    @Test func aPanelThatChangesItsRegionClearlyIsInTheCapture() {
        let outcome = ShareCheck.outcome(for: .init(panelChanged: 0.92, backgroundChanged: 0.01))
        #expect(outcome == .panelAppears)
    }

    @Test func aRegionThatChangesNoMoreThanTheRestIsEmpty() {
        #expect(ShareCheck.outcome(for: .init(panelChanged: 0.0, backgroundChanged: 0.0)) == .panelAbsent)
        #expect(ShareCheck.outcome(for: .init(panelChanged: 0.02, backgroundChanged: 0.01)) == .panelAbsent)
    }

    @Test func aScreenThatChangesByItselfCannotBeJudged() {
        // A video playing: the panel region changes as much as everything else.
        #expect(ShareCheck.outcome(for: .init(panelChanged: 0.9, backgroundChanged: 0.6)) == .inconclusive)
        #expect(ShareCheck.outcome(for: .init(panelChanged: 0.5, backgroundChanged: 0.21)) == .inconclusive)
    }

    @Test func aMiddlingDifferenceIsNotCalledEitherWay() {
        // The panel looks a lot like what is behind it: a little changed, not clearly.
        #expect(ShareCheck.outcome(for: .init(panelChanged: 0.08, backgroundChanged: 0.0)) == .inconclusive)
        #expect(ShareCheck.outcome(for: .init(panelChanged: 0.12, backgroundChanged: 0.0)) == .inconclusive)
        // A noisy screen needs a much clearer panel than a quiet one.
        #expect(ShareCheck.outcome(for: .init(panelChanged: 0.40, backgroundChanged: 0.15)) == .panelAppears)
    }

    @Test func theSentencesNameTheDisplayAndNeverClaimAConcealment() {
        let appears = ShareCheck.sentence(for: .panelAppears, displayName: "Built-in Display")
        #expect(appears.contains("If you share all of Built-in Display, people see the panel (outlined)."))
        #expect(appears.contains("Sharing another display or a single window does not show it."))
        #expect(ShareCheck.sentence(for: .panelAppears, displayName: " ").contains("all of this display"))

        let absent = ShareCheck.sentence(for: .panelAbsent, displayName: "Built-in Display")
        #expect(absent.hasPrefix("This capture did not include the panel."))
        #expect(absent.contains("sharing a window or another display is the sure way"))

        let words = ["hidden", "invisible", "private"]
        for outcome in [ShareCheck.Outcome.panelAppears, .panelAbsent, .inconclusive] {
            let text = ShareCheck.sentence(for: outcome, displayName: "Built-in Display").lowercased()
            for word in words { #expect(!text.contains(word)) }
        }
    }
}
