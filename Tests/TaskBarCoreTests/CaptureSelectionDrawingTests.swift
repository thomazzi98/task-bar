import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

@Suite("Capture selection: what is drawn")
struct CaptureSelectionDrawingTests {
    private let laptop: UInt32 = 1
    private let monitor: UInt32 = 2

    private func regionSelection(from start: CGPoint, to end: CGPoint, pointer: CGPoint = CGPoint(x: 700, y: 450)) -> CaptureSelection {
        var selection = SelectionFixture.selection(.region, pointer: pointer)
        SelectionFixture.drag(&selection, from: start, to: end)
        return selection
    }

    // MARK: Display and window

    @Test func inDisplayModeOnlyTheDisplayUnderThePointerIsClear() {
        let selection = SelectionFixture.selection(.display, pointer: CGPoint(x: 700, y: 450))
        #expect(selection.overlay(for: laptop).clear == CGRect(x: 0, y: 0, width: 1440, height: 900))
        #expect(selection.overlay(for: monitor).clear == nil)
        #expect(selection.overlay(for: laptop).handles.isEmpty)
        #expect(selection.overlay(for: laptop).sizeLabel == nil)
    }

    @Test func theSelectionIsNamedInTheMiddleOfIt() {
        #expect(SelectionFixture.selection(.display).overlay(for: laptop).caption == "Built-in Display")
        #expect(SelectionFixture.selection(.window, pointer: CGPoint(x: 600, y: 400)).overlay(for: laptop).caption == "Safari")
        #expect(SelectionFixture.selection(.window, windows: [SelectionFixture.unnamed], pointer: CGPoint(x: 1100, y: 700)).overlay(for: laptop).caption == "Window")
        let region = regionSelection(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        #expect(region.overlay(for: laptop).caption == nil)
    }

    @Test func aDisplayThatDoesNotExistHasNothingToDraw() {
        let selection = SelectionFixture.selection(.display)
        #expect(selection.overlay(for: 99) == CaptureSelection.Overlay())
    }

    @Test func inWindowModeTheWholeFrameOfTheWindowIsClear() {
        let selection = SelectionFixture.selection(.window, pointer: CGPoint(x: 600, y: 400))
        #expect(selection.overlay(for: laptop).clear == CGRect(x: 100, y: 100, width: 800, height: 600))
        #expect(selection.overlay(for: monitor).clear == nil)
    }

    @Test func aWindowIsClearEvenWhereAnotherWindowCoversIt() {
        // Notes is behind Safari at (800, 350), but pointing at it where it shows selects all of it.
        let selection = SelectionFixture.selection(.window, pointer: CGPoint(x: 1100, y: 700))
        #expect(selection.hoveredWindow?.appName == "Notes")
        #expect(selection.overlay(for: laptop).clear == CGRect(x: 500, y: 300, width: 700, height: 500))
    }

    @Test func aWindowOnTwoDisplaysIsClearOnBothInEachDisplaysOwnPoints() {
        let selection = SelectionFixture.selection(.window, windows: [SelectionFixture.straddling], pointer: CGPoint(x: -100, y: 200))
        // The window is x -300...300, y 100...500 in the capture space.
        #expect(selection.overlay(for: laptop).clear == CGRect(x: 0, y: 100, width: 300, height: 400))
        // The monitor starts at (-1920, -580).
        #expect(selection.overlay(for: monitor).clear == CGRect(x: 1620, y: 680, width: 300, height: 400))
    }

    @Test func withNoWindowEverythingIsDimmed() {
        let selection = SelectionFixture.selection(.window, pointer: CGPoint(x: 1400, y: 20))
        #expect(selection.overlay(for: laptop).clear == nil)
        #expect(selection.overlay(for: monitor).clear == nil)
    }

    // MARK: Region

    @Test func inRegionModeOnlyTheRectangleIsClearOnItsOwnDisplay() {
        let selection = regionSelection(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        #expect(selection.overlay(for: laptop).clear == CGRect(x: 200, y: 200, width: 400, height: 300))
        #expect(selection.overlay(for: monitor) == CaptureSelection.Overlay())
    }

    @Test func withoutARectangleEverythingIsDimmed() {
        let selection = SelectionFixture.selection(.region)
        #expect(selection.overlay(for: laptop) == CaptureSelection.Overlay())
    }

    @Test func aRectangleOnTheSecondDisplayIsDrawnInThatDisplaysPoints() {
        let selection = regionSelection(from: CGPoint(x: -1500, y: -400), to: CGPoint(x: -900, y: 0), pointer: CGPoint(x: -1000, y: 0))
        #expect(selection.overlay(for: monitor).clear == CGRect(x: 420, y: 180, width: 600, height: 400))
        #expect(selection.overlay(for: laptop).clear == nil)
    }

    @Test func theEightHandlesSitAtTheCornersAndTheMiddles() {
        let selection = regionSelection(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        let marks = Dictionary(uniqueKeysWithValues: selection.overlay(for: laptop).handles.map { ($0.handle, $0.center) })
        #expect(marks.count == 8)
        #expect(marks[.topLeft] == CGPoint(x: 200, y: 200))
        #expect(marks[.top] == CGPoint(x: 400, y: 200))
        #expect(marks[.topRight] == CGPoint(x: 600, y: 200))
        #expect(marks[.right] == CGPoint(x: 600, y: 350))
        #expect(marks[.bottomRight] == CGPoint(x: 600, y: 500))
        #expect(marks[.bottom] == CGPoint(x: 400, y: 500))
        #expect(marks[.bottomLeft] == CGPoint(x: 200, y: 500))
        #expect(marks[.left] == CGPoint(x: 200, y: 350))
    }

    @Test func theHandlesAreHiddenWhileTheRectangleIsBeingDrawn() {
        var selection = SelectionFixture.selection(.region)
        selection.mouseDown(at: CGPoint(x: 200, y: 200))
        selection.mouseDragged(to: CGPoint(x: 500, y: 400))
        #expect(selection.overlay(for: laptop).clear != nil)
        #expect(selection.overlay(for: laptop).handles.isEmpty)
        _ = selection.mouseUp(at: CGPoint(x: 500, y: 400))
        #expect(selection.overlay(for: laptop).handles.count == 8)
    }

    @Test func theSizeIsShownInPointsAsWidthByHeightWithItsUnit() {
        let selection = regionSelection(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 1380, y: 820))
        // With the unit, so it is not read as the size of the video: a Retina display records twice that.
        #expect(selection.overlay(for: laptop).sizeLabel?.text == "1280 \u{00D7} 720 pt")
    }

    @Test func theSizeSitsAboveTheRectangleUnlessThereIsNoRoom() {
        let roomy = regionSelection(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        #expect(roomy.overlay(for: laptop).sizeLabel?.placement == .above)

        // 29 points above the rectangle is not enough for the label; 30 is.
        let tight = regionSelection(from: CGPoint(x: 200, y: 29), to: CGPoint(x: 600, y: 300))
        #expect(tight.overlay(for: laptop).sizeLabel?.placement == .below)
        let justEnough = regionSelection(from: CGPoint(x: 200, y: 30), to: CGPoint(x: 600, y: 300))
        #expect(justEnough.overlay(for: laptop).sizeLabel?.placement == .above)
    }

    @Test func theSizeGoesInsideARectangleThatFillsTheDisplaysHeight() {
        let tall = regionSelection(from: CGPoint(x: 200, y: -10), to: CGPoint(x: 600, y: 1000))
        #expect(tall.overlay(for: laptop).sizeLabel?.placement == .inside)
        let nearTheBottom = regionSelection(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 1000))
        #expect(nearTheBottom.overlay(for: laptop).sizeLabel?.placement == .above)
    }

    @Test func noSizeIsShownOutsideRegionMode() {
        var selection = regionSelection(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        _ = selection.perform(.selectMode(.window))
        #expect(selection.overlay(for: laptop).sizeLabel == nil)
        #expect(selection.overlay(for: laptop).handles.isEmpty)
    }

    // MARK: Cursor

    @Test func theCrosshairShowsInRegionModeUntilThereIsARectangleToGrab() {
        #expect(SelectionFixture.selection(.region).cursor == .crosshair)
        var selection = regionSelection(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        selection.pointerMoved(to: CGPoint(x: 1000, y: 700))
        #expect(selection.cursor == .crosshair)
    }

    @Test func overARectangleTheCursorSaysWhatADragWouldDo() {
        var selection = regionSelection(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        selection.pointerMoved(to: CGPoint(x: 400, y: 350))
        #expect(selection.cursor == .openHand)
        selection.pointerMoved(to: CGPoint(x: 600, y: 350))
        #expect(selection.cursor == .resize(.right))
        selection.pointerMoved(to: CGPoint(x: 202, y: 198))
        #expect(selection.cursor == .resize(.topLeft))
    }

    @Test func whileDraggingTheCursorFollowsTheGestureNotThePointer() {
        var selection = regionSelection(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        selection.mouseDown(at: CGPoint(x: 400, y: 350))
        selection.mouseDragged(to: CGPoint(x: 900, y: 700))
        #expect(selection.cursor == .closedHand)
        _ = selection.mouseUp(at: CGPoint(x: 900, y: 700))

        selection.mouseDown(at: selection.regionRect.map { CGPoint(x: $0.maxX, y: $0.midY) } ?? .zero)
        selection.mouseDragged(to: CGPoint(x: 1200, y: 700))
        #expect(selection.cursor == .resize(.right))
    }

    @Test func inDisplayAndWindowModeTheCursorPointsOnlyWhereSomethingCanBeChosen() {
        #expect(SelectionFixture.selection(.display).cursor == .pointingHand)
        #expect(SelectionFixture.selection(.window, pointer: CGPoint(x: 600, y: 400)).cursor == .pointingHand)
        #expect(SelectionFixture.selection(.window, pointer: CGPoint(x: 1400, y: 20)).cursor == .arrow)
    }

    // MARK: Words

    @Test func theHelpLineFollowsTheModeAndAlwaysSaysHowToCancel() {
        var lines: [String] = []
        var selection = SelectionFixture.selection(.display)
        for mode in CaptureSelection.Mode.allCases {
            _ = selection.perform(.selectMode(mode))
            lines.append(selection.helpText)
        }
        #expect(Set(lines).count == 3)
        #expect(lines.allSatisfy { $0.contains("Esc") })
    }

    @Test func theRegionHelpChangesOnceThereIsARectangleToAdjustAndSaysTheArrowsMoveIt() {
        let empty = SelectionFixture.selection(.region)
        let drawn = regionSelection(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        #expect(empty.helpText != drawn.helpText)
        #expect(drawn.helpText.contains("Esc"))
        #expect(drawn.helpText.contains("arrow keys"))
        #expect(!empty.helpText.contains("arrow keys"))
    }

    @Test func theWindowHelpSaysTheRecordingCarriesTheSoundOfThatApp() {
        #expect(SelectionFixture.selection(.window).helpText.contains("app's sound"))
        #expect(!SelectionFixture.selection(.display).helpText.contains("sound"))
    }

    @Test func theSoundSwitchesNameTheirKeyAndSayWhatIsRecorded() {
        for isOn in [true, false] {
            #expect(CaptureSelection.microphoneHelp(isOn: isOn).hasSuffix("(M)"))
            for mode in CaptureSelection.Mode.allCases {
                #expect(CaptureSelection.systemAudioHelp(isOn: isOn, mode: mode).hasSuffix("(S)"))
            }
        }
        #expect(CaptureSelection.microphoneHelp(isOn: true) != CaptureSelection.microphoneHelp(isOn: false))
    }

    @Test func inWindowModeTheSoundSwitchIsAboutThatWindowsAppAndNotTheMac() {
        let window = CaptureSelection.systemAudioHelp(isOn: true, mode: .window)
        #expect(window.contains("this window's app"))
        #expect(!window.contains("this Mac"))
        for mode in [CaptureSelection.Mode.display, .region] {
            let help = CaptureSelection.systemAudioHelp(isOn: true, mode: mode)
            #expect(help.contains("this Mac"))
            #expect(!help.contains("window"))
        }
        #expect(CaptureSelection.systemAudioHelp(isOn: false, mode: .window).contains("this window's app"))
    }

    @Test func recordSaysWhyItCannotBePressedForEachMode() {
        #expect(SelectionFixture.selection(.display).recordBlockedReason == nil)
        #expect(SelectionFixture.selection(.window, pointer: CGPoint(x: 600, y: 400)).recordBlockedReason == nil)
        let noWindow = SelectionFixture.selection(.window, pointer: CGPoint(x: 1400, y: 20)).recordBlockedReason
        let noRegion = SelectionFixture.selection(.region).recordBlockedReason
        #expect(noWindow != nil)
        #expect(noRegion != nil)
        #expect(noWindow != noRegion)
    }

    // MARK: Control bar

    @Test func theBarIsCentredAboveTheDock() {
        let frame = CapturePickerLayout.barFrame(size: CGSize(width: 460, height: 96), displaySize: CGSize(width: 1440, height: 900), bottomInset: 70)
        #expect(frame == CGRect(x: 490, y: 710, width: 460, height: 96))
        let withoutDock = CapturePickerLayout.barFrame(size: CGSize(width: 460, height: 96), displaySize: CGSize(width: 1440, height: 900), bottomInset: 0)
        #expect(withoutDock.maxY == 900 - CapturePickerLayout.barMargin)
    }

    @Test func theBarNeverLeavesASmallDisplay() {
        let frame = CapturePickerLayout.barFrame(size: CGSize(width: 460, height: 96), displaySize: CGSize(width: 400, height: 90), bottomInset: 70)
        #expect(frame.minX == 0)
        #expect(frame.width == 400)
        #expect(frame.minY == 0)
        #expect(frame.height == 90)
    }
}
