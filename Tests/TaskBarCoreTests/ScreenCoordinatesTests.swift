import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen coordinates")
struct ScreenCoordinatesTests {
    /// A laptop (1440 x 900) as the primary display, and a monitor (1920 x 1080) to its left whose top
    /// edge is above the laptop's: in AppKit's space it spans y 400 to 1480.
    private let primaryAppKit = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let monitorAppKit = CGRect(x: -1920, y: 400, width: 1920, height: 1080)

    @Test func theFrameAtTheOriginIsThePrimaryDisplayWhateverTheOrder() {
        #expect(ScreenCoordinates.primaryHeight(ofAppKitFrames: [primaryAppKit, monitorAppKit]) == 900)
        #expect(ScreenCoordinates.primaryHeight(ofAppKitFrames: [monitorAppKit, primaryAppKit]) == 900)
        #expect(ScreenCoordinates.primaryHeight(ofAppKitFrames: [monitorAppKit]) == 1080)
        #expect(ScreenCoordinates.primaryHeight(ofAppKitFrames: []) == nil)
    }

    @Test func aDisplayAboveAndToTheLeftOfThePrimaryHasNegativeCaptureCoordinates() {
        let monitor = ScreenCoordinates.capture(fromAppKit: monitorAppKit, primaryHeight: 900)
        #expect(monitor == CGRect(x: -1920, y: -580, width: 1920, height: 1080))
        // The primary display's own top-left is the origin.
        #expect(ScreenCoordinates.capture(fromAppKit: primaryAppKit, primaryHeight: 900) == CGRect(x: 0, y: 0, width: 1440, height: 900))
    }

    @Test func aRectangleSurvivesTheRoundTripBetweenTheTwoSpaces() {
        let rect = CGRect(x: -300, y: 120, width: 640, height: 360)
        let appKit = ScreenCoordinates.appKit(fromCapture: rect, primaryHeight: 900)
        #expect(appKit == CGRect(x: -300, y: 420, width: 640, height: 360))
        #expect(ScreenCoordinates.capture(fromAppKit: appKit, primaryHeight: 900) == rect)
    }

    @Test func aPointIsFlippedAroundThePrimaryDisplaysHeight() {
        // The pointer at the bottom-left of the primary display, and 10 points above the monitor's bottom edge.
        #expect(ScreenCoordinates.capture(fromAppKit: CGPoint(x: 0, y: 0), primaryHeight: 900) == CGPoint(x: 0, y: 900))
        #expect(ScreenCoordinates.capture(fromAppKit: CGPoint(x: -100, y: 410), primaryHeight: 900) == CGPoint(x: -100, y: 490))
        let point = CGPoint(x: -100, y: 490)
        #expect(ScreenCoordinates.appKit(fromCapture: ScreenCoordinates.capture(fromAppKit: point, primaryHeight: 900), primaryHeight: 900) == point)
    }

    @Test func aRectangleBecomesLocalToItsDisplayAndBack() {
        let monitor = CGRect(x: -1920, y: -580, width: 1920, height: 1080)
        let global = CGRect(x: -1500, y: -100, width: 400, height: 300)
        let local = ScreenCoordinates.local(global, in: monitor)
        #expect(local == CGRect(x: 420, y: 480, width: 400, height: 300))
        #expect(ScreenCoordinates.global(local, in: monitor) == global)
        #expect(ScreenCoordinates.local(CGPoint(x: -1920, y: -580), in: monitor) == .zero)
        #expect(ScreenCoordinates.global(CGPoint(x: 5, y: 7), in: monitor) == CGPoint(x: -1915, y: -573))
    }

    @Test func aPointIsFoundOnTheDisplayThatHoldsItEvenWithNegativeCoordinates() {
        let displays = [
            CaptureDisplay(id: 1, name: "Primary", frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2),
            CaptureDisplay(id: 2, name: "Monitor", frame: CGRect(x: -1920, y: -580, width: 1920, height: 1080), scale: 1)
        ]
        #expect(ScreenCoordinates.display(at: CGPoint(x: 10, y: 10), in: displays)?.id == 1)
        #expect(ScreenCoordinates.display(at: CGPoint(x: -10, y: -200), in: displays)?.id == 2)
        // Beside the primary display's left edge, where the monitor still reaches (it ends at y 500).
        #expect(ScreenCoordinates.display(at: CGPoint(x: -1, y: 450), in: displays)?.id == 2)
        #expect(ScreenCoordinates.display(at: CGPoint(x: 0, y: 450), in: displays)?.id == 1)
    }

    @Test func aPointOnTheFarEdgeOfADisplayIsStillOnIt() {
        let displays = [CaptureDisplay(id: 1, name: "Primary", frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)]
        #expect(ScreenCoordinates.display(at: CGPoint(x: 1440, y: 900), in: displays)?.id == 1)
        #expect(ScreenCoordinates.display(at: CGPoint(x: 0, y: 0), in: [])?.id == nil)
    }

    @Test func aPointInTheGapBetweenDisplaysGoesToTheNearestOne() {
        let displays = [
            CaptureDisplay(id: 1, name: "Left", frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 1),
            CaptureDisplay(id: 2, name: "Right", frame: CGRect(x: 1100, y: 0, width: 1000, height: 800), scale: 1)
        ]
        #expect(ScreenCoordinates.display(at: CGPoint(x: 1030, y: 400), in: displays)?.id == 1)
        #expect(ScreenCoordinates.display(at: CGPoint(x: 1070, y: 400), in: displays)?.id == 2)
    }
}
