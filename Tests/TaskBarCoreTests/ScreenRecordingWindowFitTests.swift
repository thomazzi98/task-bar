import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: a window that is resized")
struct RecordingWindowFitTests {
    /// A window of 480 x 300 points recorded sharp on a 2x display: a canvas of 960 x 600 pixels.
    private let canvas = RecordingPixelSize(width: 960, height: 600)
    private let start = CGSize(width: 480, height: 300)

    private func fit(_ window: CGSize) -> CGRect? {
        RecordingWindowFit.destination(canvas: canvas, start: start, window: window)
    }

    @Test func aWindowThatIsTheSizeItStartedFillsTheCanvas() {
        #expect(fit(start) == nil)
    }

    @Test func aWindowThatGrewWiderIsScaledDownToFitAndCentredAcrossAndDown() throws {
        // Twice as wide: it must fit the width, so it is scaled to half, which leaves room above and below.
        let rect = try #require(fit(CGSize(width: 960, height: 300)))
        #expect(rect.width == 960)
        #expect(rect.height == 300)
        #expect(rect.minX == 0)
        #expect(rect.minY == 150, "centred: 150 pixels above and 150 below")
        #expect(rect.maxY == 450)
    }

    @Test func aWindowThatGrewTallerIsScaledToTheHeightAndCentredSideways() throws {
        let rect = try #require(fit(CGSize(width: 480, height: 600)))
        #expect(rect.height == 600)
        #expect(rect.width == 480)
        #expect(rect.minX == 240)
        #expect(rect.minY == 0)
    }

    @Test func aWindowThatGrewInBothWaysKeepsItsShape() throws {
        let window = CGSize(width: 1_000, height: 800)
        let rect = try #require(fit(window))
        let shape = rect.width / rect.height
        #expect(abs(shape - window.width / window.height) < 0.01, "not stretched")
        #expect(rect.width <= 960 && rect.height <= 600)
        // It touches the canvas on the side that decides.
        #expect(rect.height == 600 || rect.width == 960)
    }

    @Test func aWindowThatShrankStaysAtTheDensityItBeganWithAndIsCentred() throws {
        // Half the size in both ways: 2 pixels a point as before, so 480 x 300 pixels in the middle,
        // not stretched to fill the frame.
        let rect = try #require(fit(CGSize(width: 240, height: 150)))
        #expect(rect.size == CGSize(width: 480, height: 300))
        #expect(rect.origin == CGPoint(x: 240, y: 150))
    }

    @Test func aWindowIsNeverMadeBiggerThanItWasAtTheStart() throws {
        let rect = try #require(fit(CGSize(width: 100, height: 60)))
        #expect(rect.width <= 200 + 2)
        #expect(rect.height <= 120 + 2)
    }

    @Test func theRectangleIsAlwaysInsideTheCanvasAndMadeOfEvenPixels() {
        let sizes: [CGSize] = [
            CGSize(width: 1, height: 1), CGSize(width: 3_000, height: 20), CGSize(width: 20, height: 3_000), CGSize(width: 481, height: 299),
            CGSize(width: 333.3, height: 777.7), CGSize(width: 4_000, height: 4_000)
        ]
        for window in sizes {
            guard let rect = fit(window) else { continue }
            #expect(rect.minX >= 0 && rect.minY >= 0, "\(window)")
            #expect(rect.maxX <= 960 && rect.maxY <= 600, "\(window)")
            #expect(Int(rect.width) % 2 == 0 && Int(rect.height) % 2 == 0, "\(window)")
            #expect(Int(rect.minX) % 2 == 0 && Int(rect.minY) % 2 == 0, "\(window)")
            #expect(rect.width >= 2 && rect.height >= 2, "\(window)")
        }
    }

    @Test func aWindowThatIsAHairOffItsStartingSizeStillFillsTheCanvas() {
        #expect(fit(CGSize(width: 480.4, height: 299.7)) == nil)
    }

    @Test func nonsenseSizesGiveNoRectangleInsteadOfTrapping() {
        #expect(fit(.zero) == nil)
        #expect(fit(CGSize(width: -5, height: 100)) == nil)
        #expect(fit(CGSize(width: CGFloat.infinity, height: 100)) == nil)
        #expect(fit(CGSize(width: CGFloat.nan, height: 100)) == nil)
        #expect(RecordingWindowFit.destination(canvas: RecordingPixelSize(width: 0, height: 0), start: start, window: start) == nil)
        #expect(RecordingWindowFit.destination(canvas: canvas, start: .zero, window: start) == nil)
    }

    @Test func twoSizesFractionsOfAPointApartAreTheSameWindow() {
        #expect(RecordingWindowFit.isSameSize(CGSize(width: 480, height: 302), CGSize(width: 480.2, height: 301.9)))
        #expect(!RecordingWindowFit.isSameSize(CGSize(width: 480, height: 302), CGSize(width: 481, height: 302)))
    }

    @Test func aWindowResizedWithAnOddSizedCanvasCentresWithoutLeavingTheCanvas() throws {
        // The canvas is always even in practice, but an odd request must still be inside it.
        let rect = try #require(RecordingWindowFit.destination(
            canvas: RecordingPixelSize(width: 641, height: 361), start: CGSize(width: 641, height: 361), window: CGSize(width: 1_282, height: 361)
        ))
        #expect(rect.maxX <= 641 && rect.maxY <= 361)
    }
}
