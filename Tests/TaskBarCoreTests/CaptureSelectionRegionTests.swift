import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

@Suite("Capture selection: region")
struct CaptureSelectionRegionTests {
    private let start = CGRect(x: 200, y: 200, width: 400, height: 300)

    /// A selection in Region mode on the laptop with `start` already drawn.
    private func drawn(_ rect: CGRect? = nil) -> CaptureSelection {
        var selection = SelectionFixture.selection(.region)
        let rect = rect ?? start
        SelectionFixture.drag(&selection, from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.maxY))
        return selection
    }

    // MARK: Drawing

    @Test func aDragDrawsTheRectangleBetweenPressAndRelease() {
        var selection = SelectionFixture.selection(.region)
        let reaction = SelectionFixture.drag(&selection, from: CGPoint(x: 200, y: 200), through: [CGPoint(x: 400, y: 300)], to: CGPoint(x: 600, y: 500))
        #expect(selection.regionRect == start)
        // Nothing starts on release: the rectangle is adjusted first.
        #expect(reaction == .none)
        #expect(selection.canRecord)
    }

    @Test func aDragUpAndToTheLeftDrawsTheSameRectangle() {
        var selection = SelectionFixture.selection(.region)
        SelectionFixture.drag(&selection, from: CGPoint(x: 600, y: 500), to: CGPoint(x: 200, y: 200))
        #expect(selection.regionRect == start)
    }

    @Test func theRectangleIsOnWholePoints() {
        var selection = SelectionFixture.selection(.region)
        SelectionFixture.drag(&selection, from: CGPoint(x: 200.4, y: 200.6), to: CGPoint(x: 600.4, y: 500.2))
        #expect(selection.regionRect == CGRect(x: 200, y: 201, width: 400, height: 299))
    }

    @Test func theRectangleIsKeptInsideTheDisplayWhereTheDragBegan() {
        var selection = SelectionFixture.selection(.region)
        SelectionFixture.drag(&selection, from: CGPoint(x: 1300, y: 800), to: CGPoint(x: 1600, y: 1000))
        #expect(selection.regionRect == CGRect(x: 1300, y: 800, width: 140, height: 100))

        // Dragged past the left edge of the laptop, onto the monitor: it stops at the laptop's edge.
        var other = SelectionFixture.selection(.region)
        SelectionFixture.drag(&other, from: CGPoint(x: 100, y: 100), to: CGPoint(x: -50, y: -50))
        #expect(other.regionRect == CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    @Test func aRegionNeverSpansTwoDisplays() throws {
        var selection = SelectionFixture.selection(.region)
        // Begun on the monitor, taken across to the laptop.
        SelectionFixture.drag(&selection, from: CGPoint(x: -500, y: 100), to: CGPoint(x: 300, y: 300))
        #expect(selection.regionDisplayID == 2)
        #expect(selection.regionRect == CGRect(x: -500, y: 100, width: 500, height: 200))
        let monitor = SelectionFixture.monitor.frame
        #expect(monitor.contains(try #require(selection.regionRect)))
    }

    @Test func aRectangleTooSmallToBeARegionIsDiscarded() {
        var selection = SelectionFixture.selection(.region)
        SelectionFixture.drag(&selection, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 247, y: 300))
        #expect(selection.regionRect == nil)
        #expect(!selection.canRecord)

        SelectionFixture.drag(&selection, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 300, y: 247))
        #expect(selection.regionRect == nil)
    }

    @Test func aRectangleOfExactlyTheMinimumIsKept() {
        var selection = SelectionFixture.selection(.region)
        SelectionFixture.drag(&selection, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 248, y: 248))
        #expect(selection.regionRect == CGRect(x: 200, y: 200, width: 48, height: 48))
        #expect(selection.canRecord)
    }

    @Test func aTooSmallNewRectangleTakesTheOldOneWithIt() {
        var selection = drawn()
        SelectionFixture.drag(&selection, from: CGPoint(x: 1000, y: 700), to: CGPoint(x: 1010, y: 710))
        #expect(selection.regionRect == nil)
    }

    @Test func aClickOutsideTheRectangleLeavesItAlone() {
        var selection = drawn()
        selection.mouseDown(at: CGPoint(x: 1000, y: 700))
        #expect(selection.mouseUp(at: CGPoint(x: 1000, y: 700)) == .none)
        #expect(selection.regionRect == start)

        // A press that wobbles by a few points is still a click.
        selection.mouseDown(at: CGPoint(x: 1000, y: 700))
        selection.mouseDragged(to: CGPoint(x: 1003, y: 701))
        _ = selection.mouseUp(at: CGPoint(x: 1003, y: 701))
        #expect(selection.regionRect == start)
    }

    @Test func aDragThatStartsOutsideDrawsANewRectangle() {
        var selection = drawn()
        SelectionFixture.drag(&selection, from: CGPoint(x: 1000, y: 700), to: CGPoint(x: 1200, y: 850))
        #expect(selection.regionRect == CGRect(x: 1000, y: 700, width: 200, height: 150))
    }

    @Test func aDragOnAnotherDisplayDrawsTheNewRectangleThere() {
        var selection = drawn()
        SelectionFixture.drag(&selection, from: CGPoint(x: -1000, y: 0), to: CGPoint(x: -700, y: 200))
        #expect(selection.regionDisplayID == 2)
        #expect(selection.regionRect == CGRect(x: -1000, y: 0, width: 300, height: 200))
    }

    @Test func theOldRectangleStaysWhileTheNewOneIsOnlyAPress() {
        var selection = drawn()
        selection.mouseDown(at: CGPoint(x: 1000, y: 700))
        selection.mouseDragged(to: CGPoint(x: 1002, y: 700))
        #expect(selection.regionRect == start)
        #expect(!selection.isAdjustingRegion)
        selection.mouseDragged(to: CGPoint(x: 1100, y: 800))
        #expect(selection.isAdjustingRegion)
    }

    // MARK: Handles

    @Test func eachHandleIsGrabbedAtItsOwnPlace() {
        let rect = start
        #expect(CaptureSelection.handle(at: CGPoint(x: 200, y: 200), of: rect) == .topLeft)
        #expect(CaptureSelection.handle(at: CGPoint(x: 400, y: 200), of: rect) == .top)
        #expect(CaptureSelection.handle(at: CGPoint(x: 600, y: 200), of: rect) == .topRight)
        #expect(CaptureSelection.handle(at: CGPoint(x: 600, y: 350), of: rect) == .right)
        #expect(CaptureSelection.handle(at: CGPoint(x: 600, y: 500), of: rect) == .bottomRight)
        #expect(CaptureSelection.handle(at: CGPoint(x: 400, y: 500), of: rect) == .bottom)
        #expect(CaptureSelection.handle(at: CGPoint(x: 200, y: 500), of: rect) == .bottomLeft)
        #expect(CaptureSelection.handle(at: CGPoint(x: 200, y: 350), of: rect) == .left)
    }

    @Test func aHandleCanBeMissedByTheSlopOnEitherSideOfTheEdge() {
        let rect = start
        #expect(CaptureSelection.handle(at: CGPoint(x: 193, y: 350), of: rect) == .left)
        #expect(CaptureSelection.handle(at: CGPoint(x: 192, y: 350), of: rect) == nil)
        #expect(CaptureSelection.handle(at: CGPoint(x: 207, y: 350), of: rect) == .left)
        #expect(CaptureSelection.handle(at: CGPoint(x: 208, y: 350), of: rect) == nil)
        #expect(CaptureSelection.handle(at: CGPoint(x: 607, y: 350), of: rect) == .right)
        #expect(CaptureSelection.handle(at: CGPoint(x: 400, y: 193), of: rect) == .top)
        #expect(CaptureSelection.handle(at: CGPoint(x: 400, y: 507), of: rect) == .bottom)
    }

    @Test func aWholeEdgeCanBeGrabbedAndACornerWinsWhereTwoMeet() {
        let rect = start
        #expect(CaptureSelection.handle(at: CGPoint(x: 300, y: 200), of: rect) == .top)
        #expect(CaptureSelection.handle(at: CGPoint(x: 250, y: 497), of: rect) == .bottom)
        #expect(CaptureSelection.handle(at: CGPoint(x: 205, y: 205), of: rect) == .topLeft)
        #expect(CaptureSelection.handle(at: CGPoint(x: 595, y: 505), of: rect) == .bottomRight)
        #expect(CaptureSelection.handle(at: CGPoint(x: 100, y: 100), of: rect) == nil)
    }

    @Test func theSmallestRegionStillHasRoomToMoveInside() {
        let rect = CGRect(x: 300, y: 300, width: 48, height: 48)
        #expect(CaptureSelection.handle(at: CGPoint(x: 324, y: 324), of: rect) == nil)
        #expect(CaptureSelection.handle(at: CGPoint(x: 316, y: 324), of: rect) == nil)
        #expect(CaptureSelection.handle(at: CGPoint(x: 307, y: 324), of: rect) == .left)
        #expect(CaptureSelection.handle(at: CGPoint(x: 308, y: 324), of: rect) == nil)
    }

    // MARK: Resizing

    @Test func draggingAHandleMovesOnlyItsEdges() {
        var right = drawn()
        SelectionFixture.drag(&right, from: CGPoint(x: 600, y: 350), to: CGPoint(x: 700, y: 390))
        #expect(right.regionRect == CGRect(x: 200, y: 200, width: 500, height: 300))

        var topLeft = drawn()
        SelectionFixture.drag(&topLeft, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 150, y: 100))
        #expect(topLeft.regionRect == CGRect(x: 150, y: 100, width: 450, height: 400))

        var bottom = drawn()
        SelectionFixture.drag(&bottom, from: CGPoint(x: 400, y: 500), to: CGPoint(x: 430, y: 600))
        #expect(bottom.regionRect == CGRect(x: 200, y: 200, width: 400, height: 400))

        var bottomLeft = drawn()
        SelectionFixture.drag(&bottomLeft, from: CGPoint(x: 200, y: 500), to: CGPoint(x: 250, y: 550))
        #expect(bottomLeft.regionRect == CGRect(x: 250, y: 200, width: 350, height: 350))
    }

    @Test func aHandleGrabbedOffTheEdgeDoesNotJump() {
        var selection = drawn()
        // Five points outside the right edge: the edge moves by what the pointer moves, not to it.
        SelectionFixture.drag(&selection, from: CGPoint(x: 605, y: 350), to: CGPoint(x: 705, y: 350))
        #expect(selection.regionRect == CGRect(x: 200, y: 200, width: 500, height: 300))
    }

    @Test func resizingStopsAtTheEdgesOfTheDisplay() {
        var right = drawn()
        SelectionFixture.drag(&right, from: CGPoint(x: 600, y: 350), to: CGPoint(x: 5000, y: 350))
        #expect(right.regionRect == CGRect(x: 200, y: 200, width: 1240, height: 300))

        var left = drawn()
        // The pointer goes onto the monitor; the edge stops at the laptop's.
        SelectionFixture.drag(&left, from: CGPoint(x: 200, y: 350), to: CGPoint(x: -100, y: 350))
        #expect(left.regionRect == CGRect(x: 0, y: 200, width: 600, height: 300))

        var corner = drawn()
        SelectionFixture.drag(&corner, from: CGPoint(x: 600, y: 500), to: CGPoint(x: 5000, y: 5000))
        #expect(corner.regionRect == CGRect(x: 200, y: 200, width: 1240, height: 700))

        var top = drawn()
        SelectionFixture.drag(&top, from: CGPoint(x: 400, y: 200), to: CGPoint(x: 400, y: -300))
        #expect(top.regionRect == CGRect(x: 200, y: 0, width: 400, height: 500))
    }

    @Test func resizingStopsAtTheMinimumAndNeverFlipsOver() {
        var shrunk = drawn()
        SelectionFixture.drag(&shrunk, from: CGPoint(x: 600, y: 350), to: CGPoint(x: 210, y: 350))
        #expect(shrunk.regionRect == CGRect(x: 200, y: 200, width: 48, height: 300))

        var pushed = drawn()
        SelectionFixture.drag(&pushed, from: CGPoint(x: 200, y: 350), to: CGPoint(x: 900, y: 350))
        #expect(pushed.regionRect == CGRect(x: 552, y: 200, width: 48, height: 300))

        var squeezed = drawn()
        SelectionFixture.drag(&squeezed, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 900, y: 900))
        #expect(squeezed.regionRect == CGRect(x: 552, y: 452, width: 48, height: 48))
        #expect(squeezed.canRecord)
    }

    @Test func resizingOnTheSecondDisplayUsesThatDisplaysEdges() {
        var selection = SelectionFixture.selection(.region, pointer: CGPoint(x: -1000, y: 0))
        SelectionFixture.drag(&selection, from: CGPoint(x: -1500, y: -400), to: CGPoint(x: -900, y: 0))
        // The left edge, taken beyond the monitor's own left edge at -1920.
        SelectionFixture.drag(&selection, from: CGPoint(x: -1500, y: -200), to: CGPoint(x: -4000, y: -200))
        #expect(selection.regionRect == CGRect(x: -1920, y: -400, width: 1020, height: 400))
        // And the bottom, past its bottom edge at 500.
        SelectionFixture.drag(&selection, from: CGPoint(x: -1400, y: 0), to: CGPoint(x: -1400, y: 5000))
        #expect(selection.regionRect == CGRect(x: -1920, y: -400, width: 1020, height: 900))
    }

    // MARK: Moving

    @Test func draggingInsideMovesTheRectangleWithoutResizingIt() {
        var selection = drawn()
        SelectionFixture.drag(&selection, from: CGPoint(x: 400, y: 350), to: CGPoint(x: 450, y: 400))
        #expect(selection.regionRect == CGRect(x: 250, y: 250, width: 400, height: 300))
    }

    @Test func movingStopsAtEveryEdgeOfTheDisplayAndKeepsTheSize() {
        var farAway = drawn()
        SelectionFixture.drag(&farAway, from: CGPoint(x: 400, y: 350), to: CGPoint(x: 5000, y: 5000))
        #expect(farAway.regionRect == CGRect(x: 1040, y: 600, width: 400, height: 300))

        var nearOrigin = drawn()
        SelectionFixture.drag(&nearOrigin, from: CGPoint(x: 400, y: 350), to: CGPoint(x: -5000, y: -5000))
        #expect(nearOrigin.regionRect == CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    @Test func movingKeepsTheGrabbedPointUnderThePointer() {
        var selection = drawn()
        selection.mouseDown(at: CGPoint(x: 300, y: 300))
        selection.mouseDragged(to: CGPoint(x: 310, y: 330))
        selection.mouseDragged(to: CGPoint(x: 320, y: 360))
        #expect(selection.regionRect == CGRect(x: 220, y: 260, width: 400, height: 300))
        _ = selection.mouseUp(at: CGPoint(x: 320, y: 360))
        #expect(selection.regionRect == CGRect(x: 220, y: 260, width: 400, height: 300))
    }

    @Test func movingOnTheSecondDisplayStaysOnIt() {
        var selection = SelectionFixture.selection(.region, pointer: CGPoint(x: -1000, y: 0))
        SelectionFixture.drag(&selection, from: CGPoint(x: -1500, y: -400), to: CGPoint(x: -900, y: 0))
        SelectionFixture.drag(&selection, from: CGPoint(x: -1200, y: -200), to: CGPoint(x: 800, y: -200))
        #expect(selection.regionRect == CGRect(x: -600, y: -400, width: 600, height: 400))
        #expect(selection.regionDisplayID == 2)
    }

    // MARK: Nudging

    @Test func theArrowKeysMoveTheRectangleByOnePointOrTenWithShift() {
        var selection = drawn()
        _ = selection.perform(.nudge(dx: 1, dy: 0, isLarge: false))
        #expect(selection.regionRect == CGRect(x: 201, y: 200, width: 400, height: 300))
        _ = selection.perform(.nudge(dx: 0, dy: -1, isLarge: false))
        #expect(selection.regionRect == CGRect(x: 201, y: 199, width: 400, height: 300))
        _ = selection.perform(.nudge(dx: -1, dy: 1, isLarge: true))
        #expect(selection.regionRect == CGRect(x: 191, y: 209, width: 400, height: 300))
    }

    @Test func nudgingStopsAtTheEdgesOfTheDisplay() {
        var selection = drawn(CGRect(x: 0, y: 0, width: 400, height: 300))
        _ = selection.perform(.nudge(dx: -1, dy: -1, isLarge: true))
        #expect(selection.regionRect == CGRect(x: 0, y: 0, width: 400, height: 300))

        var bottomRight = drawn(CGRect(x: 1040, y: 600, width: 400, height: 300))
        _ = bottomRight.perform(.nudge(dx: 1, dy: 1, isLarge: true))
        #expect(bottomRight.regionRect == CGRect(x: 1040, y: 600, width: 400, height: 300))
        _ = bottomRight.perform(.nudge(dx: -1, dy: 0, isLarge: false))
        #expect(bottomRight.regionRect == CGRect(x: 1039, y: 600, width: 400, height: 300))
    }

    @Test func nudgingDoesNothingOutsideRegionModeOrWithoutARectangle() {
        var selection = drawn()
        _ = selection.perform(.selectMode(.display))
        _ = selection.perform(.nudge(dx: 1, dy: 0, isLarge: true))
        #expect(selection.regionRect == start)

        var empty = SelectionFixture.selection(.region)
        #expect(empty.perform(.nudge(dx: 1, dy: 0, isLarge: false)) == .none)
        #expect(empty.regionRect == nil)
    }

    // MARK: Choosing

    @Test func theChoiceIsTheRectangleInTheDisplaysOwnPoints() {
        let selection = drawn()
        #expect(selection.choice?.target == .region(displayID: 1, rect: start))
        #expect(selection.choice?.name == "Region")
    }

    @Test func aRectangleOnTheSecondDisplayIsStatedFromThatDisplaysTopLeft() {
        var selection = SelectionFixture.selection(.region, pointer: CGPoint(x: -1000, y: 0))
        // The monitor starts at (-1920, -580): this rectangle is 420 points in and 180 down.
        SelectionFixture.drag(&selection, from: CGPoint(x: -1500, y: -400), to: CGPoint(x: -900, y: 0))
        #expect(selection.choice?.target == .region(displayID: 2, rect: CGRect(x: 420, y: 180, width: 600, height: 400)))
    }

    @Test func theRectangleIsInPointsWhateverTheScaleOfTheDisplay() {
        // The laptop is 2 pixels per point and the monitor 1: the same drag of 400 x 300 points is
        // 400 x 300 on both, and it is for the recorder to turn points into pixels.
        let onLaptop = drawn()
        var onMonitor = SelectionFixture.selection(.region, pointer: CGPoint(x: -1000, y: 0))
        SelectionFixture.drag(&onMonitor, from: CGPoint(x: -1000, y: -100), to: CGPoint(x: -600, y: 200))
        guard case .region(_, let laptopRect)? = onLaptop.choice?.target,
              case .region(_, let monitorRect)? = onMonitor.choice?.target
        else { Issue.record("Both should be regions"); return }
        #expect(laptopRect.size == CGSize(width: 400, height: 300))
        #expect(monitorRect.size == CGSize(width: 400, height: 300))
        #expect(monitorRect.origin == CGPoint(x: 920, y: 480))
    }

    @Test func returnRecordsTheRectangleOnceItIsThere() {
        var selection = SelectionFixture.selection(.region)
        #expect(selection.perform(.confirm) == .none)
        #expect(selection.recordBlockedReason != nil)

        SelectionFixture.drag(&selection, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        guard case .chosen(let choice) = selection.perform(.confirm) else { Issue.record("Return should choose"); return }
        #expect(choice.target == .region(displayID: 1, rect: start))
    }

    @Test func aClickInsideTheRectangleDoesNotRecordIt() {
        var selection = drawn()
        selection.mouseDown(at: CGPoint(x: 400, y: 350))
        #expect(selection.mouseUp(at: CGPoint(x: 400, y: 350)) == .none)
        #expect(selection.regionRect == start)
    }

    @Test func aRectangleStillBeingDrawnCannotBeRecorded() {
        var selection = SelectionFixture.selection(.region)
        selection.mouseDown(at: CGPoint(x: 200, y: 200))
        selection.mouseDragged(to: CGPoint(x: 300, y: 300))
        #expect(selection.isAdjustingRegion)
        #expect(selection.choice != nil)
        #expect(!selection.canRecord)
        _ = selection.mouseUp(at: CGPoint(x: 300, y: 300))
        #expect(selection.canRecord)
    }
}
