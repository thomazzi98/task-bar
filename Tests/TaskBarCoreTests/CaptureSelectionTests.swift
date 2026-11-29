import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

/// A laptop as the primary display, a monitor to its left and above it (so its coordinates are
/// negative), and windows in front-to-back order, some of them overlapping.
enum SelectionFixture {
    static let primaryHeight: CGFloat = 900

    static let laptop = CaptureDisplay(
        id: 1, name: "Built-in Display", frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2
    )
    /// 1920 x 1080 at one pixel per point, left of the laptop with its top edge above the laptop's.
    static let monitor = CaptureDisplay(
        id: 2, name: "LG Monitor",
        frame: ScreenCoordinates.capture(
            fromAppKit: CGRect(x: -1920, y: 400, width: 1920, height: 1080), primaryHeight: primaryHeight
        ),
        scale: 1
    )

    static let safari = CaptureWindow(id: 10, frame: CGRect(x: 100, y: 100, width: 800, height: 600), appName: "Safari", title: "Docs")
    static let notes = CaptureWindow(id: 11, frame: CGRect(x: 500, y: 300, width: 700, height: 500), appName: "Notes")
    static let mail = CaptureWindow(id: 12, frame: CGRect(x: 50, y: 50, width: 300, height: 200), appName: "Mail")
    /// Spans the monitor and the laptop.
    static let straddling = CaptureWindow(id: 13, frame: CGRect(x: -300, y: 100, width: 600, height: 400), appName: "Terminal")
    static let sliver = CaptureWindow(id: 14, frame: CGRect(x: 1300, y: 100, width: 39, height: 300), appName: "Helper")
    static let unnamed = CaptureWindow(id: 15, frame: CGRect(x: 1000, y: 650, width: 300, height: 200), appName: "")

    static func candidates(windows: [CaptureWindow] = [safari, notes, mail]) -> CaptureCandidates {
        CaptureCandidates(displays: [laptop, monitor], windows: windows)
    }

    static func selection(
        _ mode: CaptureSelection.Mode = .display,
        windows: [CaptureWindow] = [safari, notes, mail],
        pointer: CGPoint? = CGPoint(x: 700, y: 450),
        region: CaptureSelection.RememberedRegion? = nil
    ) -> CaptureSelection {
        CaptureSelection(
            candidates: candidates(windows: windows),
            memory: CaptureSelection.Memory(mode: mode, region: region),
            pointer: pointer
        )
    }

    /// A drag with the pointer going through `waypoints`, as AppKit delivers it.
    @discardableResult
    static func drag(_ selection: inout CaptureSelection, from start: CGPoint, through waypoints: [CGPoint] = [], to end: CGPoint) -> CaptureSelection.Reaction {
        selection.mouseDown(at: start)
        for point in waypoints { selection.mouseDragged(to: point) }
        selection.mouseDragged(to: end)
        return selection.mouseUp(at: end)
    }
}

@Suite("Capture selection: modes and choices")
struct CaptureSelectionTests {
    // MARK: Display

    @Test func theDisplayUnderThePointerIsSelectedFromTheStart() throws {
        let onLaptop = SelectionFixture.selection(.display, pointer: CGPoint(x: 700, y: 450))
        #expect(onLaptop.choice?.target == .display(id: 1))
        #expect(onLaptop.choice?.name == "Built-in Display")

        let onMonitor = SelectionFixture.selection(.display, pointer: CGPoint(x: -500, y: 100))
        #expect(onMonitor.choice?.target == .display(id: 2))
        #expect(onMonitor.choice?.name == "LG Monitor")
    }

    @Test func withoutAPointerThePrimaryDisplayIsSelected() {
        let selection = SelectionFixture.selection(.display, pointer: nil)
        #expect(selection.choice?.target == .display(id: 1))
    }

    @Test func movingThePointerToAnotherDisplayChangesTheSelection() {
        var selection = SelectionFixture.selection(.display)
        selection.pointerMoved(to: CGPoint(x: -1000, y: 0))
        #expect(selection.choice?.target == .display(id: 2))
        selection.pointerMoved(to: CGPoint(x: 1, y: 1))
        #expect(selection.choice?.target == .display(id: 1))
    }

    @Test func aClickOnADisplayRecordsIt() {
        var selection = SelectionFixture.selection(.display, pointer: nil)
        selection.pointerMoved(to: CGPoint(x: -400, y: -300))
        selection.mouseDown(at: CGPoint(x: -400, y: -300))
        let reaction = selection.mouseUp(at: CGPoint(x: -402, y: -299))
        guard case .chosen(let choice) = reaction else { Issue.record("A click should choose"); return }
        #expect(choice.target == .display(id: 2))
    }

    @Test func aPressThatTravelsFarIsNotAClick() {
        var selection = SelectionFixture.selection(.display)
        selection.mouseDown(at: CGPoint(x: 700, y: 450))
        selection.mouseDragged(to: CGPoint(x: 760, y: 450))
        #expect(selection.mouseUp(at: CGPoint(x: 760, y: 450)) == .none)
    }

    @Test func aReleaseWithoutAPressDoesNothing() {
        var selection = SelectionFixture.selection(.display)
        #expect(selection.mouseUp(at: CGPoint(x: 700, y: 450)) == .none)
    }

    @Test func returnRecordsTheDisplayUnderThePointer() {
        var selection = SelectionFixture.selection(.display)
        guard case .chosen(let choice) = selection.perform(.confirm) else { Issue.record("Return should choose"); return }
        #expect(choice.target == .display(id: 1))
    }

    @Test func thePointerOverTheControlBarKeepsWhatWasSelected() {
        var selection = SelectionFixture.selection(.display, pointer: CGPoint(x: -500, y: 100))
        selection.pointerMoved(to: nil)
        #expect(selection.choice?.target == .display(id: 2))
    }

    // MARK: Window

    @Test func theFrontmostWindowUnderThePointerIsSelected() {
        // Safari and Notes both cover (600, 400); Safari is in front.
        let selection = SelectionFixture.selection(.window, pointer: CGPoint(x: 600, y: 400))
        #expect(selection.choice?.target == .window(id: 10))
        #expect(selection.choice?.name == "Safari")
    }

    @Test func aWindowBehindAnotherIsSelectedWhereItShows() {
        // Only Notes covers (1100, 700); only Mail covers (60, 60).
        #expect(SelectionFixture.selection(.window, pointer: CGPoint(x: 1100, y: 700)).choice?.target == .window(id: 11))
        #expect(SelectionFixture.selection(.window, pointer: CGPoint(x: 60, y: 60)).choice?.target == .window(id: 12))
    }

    @Test func windowsAreHitInTheOrderTheyAreGiven() {
        let reversed = SelectionFixture.selection(.window, windows: [SelectionFixture.notes, SelectionFixture.safari], pointer: CGPoint(x: 600, y: 400))
        #expect(reversed.choice?.target == .window(id: 11))
    }

    @Test func windowsTooSmallToBeRealAreNotOffered() {
        let sliver = SelectionFixture.selection(.window, windows: [SelectionFixture.sliver], pointer: CGPoint(x: 1310, y: 200))
        #expect(sliver.choice == nil)
        #expect(sliver.candidates.windows.isEmpty)

        let exactlyEnough = CaptureWindow(id: 20, frame: CGRect(x: 1300, y: 100, width: 40, height: 40), appName: "Palette")
        let atTheLimit = SelectionFixture.selection(.window, windows: [exactlyEnough], pointer: CGPoint(x: 1310, y: 110))
        #expect(atTheLimit.choice?.target == .window(id: 20))
    }

    @Test func aSmallWindowDoesNotHideTheOneBehindIt() {
        let palette = CaptureWindow(id: 21, frame: CGRect(x: 110, y: 110, width: 39, height: 39), appName: "Palette")
        let selection = SelectionFixture.selection(.window, windows: [palette, SelectionFixture.safari], pointer: CGPoint(x: 120, y: 120))
        #expect(selection.choice?.target == .window(id: 10))
    }

    @Test func withNoWindowUnderThePointerThereIsNothingToRecord() {
        var selection = SelectionFixture.selection(.window, pointer: CGPoint(x: 1400, y: 20))
        #expect(selection.choice == nil)
        #expect(!selection.canRecord)
        #expect(selection.recordBlockedReason != nil)
        #expect(selection.perform(.confirm) == .none)

        selection.mouseDown(at: CGPoint(x: 1400, y: 20))
        #expect(selection.mouseUp(at: CGPoint(x: 1400, y: 20)) == .none)
    }

    @Test func theWindowPointedAtStaysSelectedWhileThePointerIsOnTheControlBar() {
        var selection = SelectionFixture.selection(.window, pointer: CGPoint(x: 600, y: 400))
        selection.pointerMoved(to: nil)
        #expect(selection.choice?.target == .window(id: 10))
        #expect(selection.canRecord)
    }

    @Test func aWindowIsFoundOnTheSecondDisplayToo() {
        let selection = SelectionFixture.selection(.window, windows: [SelectionFixture.straddling, SelectionFixture.safari], pointer: CGPoint(x: -100, y: 200))
        #expect(selection.choice?.target == .window(id: 13))
    }

    @Test func aWindowWithoutAnApplicationNameIsCalledWindow() {
        let selection = SelectionFixture.selection(.window, windows: [SelectionFixture.unnamed], pointer: CGPoint(x: 1100, y: 700))
        #expect(selection.choice?.name == "Window")
    }

    @Test func aClickOnAWindowRecordsIt() {
        var selection = SelectionFixture.selection(.window, pointer: nil)
        selection.mouseDown(at: CGPoint(x: 1100, y: 700))
        guard case .chosen(let choice) = selection.mouseUp(at: CGPoint(x: 1100, y: 700)) else { Issue.record("A click should choose"); return }
        #expect(choice.target == .window(id: 11))
        #expect(choice.name == "Notes")
    }

    // MARK: Modes

    @Test func modesAreChosenAndCycledWithWraparound() {
        var selection = SelectionFixture.selection(.display)
        #expect(selection.perform(.selectMode(.region)) == .none)
        #expect(selection.mode == .region)
        _ = selection.perform(.cycleMode(forward: true))
        #expect(selection.mode == .display)
        _ = selection.perform(.cycleMode(forward: false))
        #expect(selection.mode == .region)
        _ = selection.perform(.cycleMode(forward: false))
        #expect(selection.mode == .window)
    }

    @Test func switchingModeKeepsWhatWasPointedAtAndTheRegionDrawn() {
        var selection = SelectionFixture.selection(.region)
        SelectionFixture.drag(&selection, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 600, y: 500))
        let drawn = selection.regionRect
        _ = selection.perform(.selectMode(.window))
        #expect(selection.choice?.target == .window(id: 10))
        _ = selection.perform(.selectMode(.region))
        #expect(selection.regionRect == drawn)
    }

    @Test func switchingModeInTheMiddleOfADragEndsTheDrag() {
        var selection = SelectionFixture.selection(.region)
        selection.mouseDown(at: CGPoint(x: 200, y: 200))
        selection.mouseDragged(to: CGPoint(x: 400, y: 400))
        _ = selection.perform(.selectMode(.display))
        selection.mouseDragged(to: CGPoint(x: 900, y: 800))
        #expect(selection.regionRect == CGRect(x: 200, y: 200, width: 200, height: 200))
    }

    // MARK: Toggles, cancel

    @Test func theSoundSourcesGoIntoTheChoice() {
        var selection = SelectionFixture.selection(.display)
        #expect(selection.choice?.capturesMicrophone == true)
        #expect(selection.choice?.capturesSystemAudio == true)
        selection.toggleMicrophone()
        #expect(selection.choice?.capturesMicrophone == false)
        #expect(selection.choice?.capturesSystemAudio == true)
        selection.toggleSystemAudio()
        #expect(selection.choice?.capturesSystemAudio == false)
        selection.toggleMicrophone()
        #expect(selection.choice?.capturesMicrophone == true)
    }

    @Test func theKeysForTheSoundsPressTheSameSwitchesTheBarHas() {
        var selection = SelectionFixture.selection(.display)
        _ = selection.perform(.toggleMicrophone)
        #expect(!selection.capturesMicrophone)
        #expect(selection.capturesSystemAudio)
        _ = selection.perform(.toggleSystemAudio)
        #expect(!selection.capturesSystemAudio)
        _ = selection.perform(.toggleMicrophone)
        #expect(selection.capturesMicrophone)
    }

    @Test func theSwitchesWorkInEveryModeAndNeverEndThePicker() {
        for mode in CaptureSelection.Mode.allCases {
            var selection = SelectionFixture.selection(mode)
            let microphone = selection.perform(.toggleMicrophone)
            let sound = selection.perform(.toggleSystemAudio)
            #expect(microphone == .none)
            #expect(sound == .none)
            #expect(selection.mode == mode)
        }
    }

    @Test func onlyTheArrowsRepeatWhenAKeyIsHeld() {
        // A Return held down from the button that opened the picker must not record, nor repeat.
        #expect(CaptureSelection.Command.nudge(dx: 1, dy: 0, isLarge: false).repeatsWhenHeld)
        #expect(CaptureSelection.Command.nudge(dx: 0, dy: -1, isLarge: true).repeatsWhenHeld)
        let others: [CaptureSelection.Command] = [
            .cancel, .confirm, .selectMode(.window), .cycleMode(forward: true), .toggleMicrophone, .toggleSystemAudio
        ]
        for command in others { #expect(!command.repeatsWhenHeld) }
    }

    @Test func aChangeOfDisplaysClosesThePickerOnlyWhenTheDisplaysAreNotWhereTheyWere() {
        let opened = [SelectionFixture.laptop, SelectionFixture.monitor]
        // The system also reports a change when a display wakes: the same displays, nothing moved.
        #expect(!CaptureSelection.displaysDiffer(opened, [SelectionFixture.monitor, SelectionFixture.laptop]))
        var renamed = SelectionFixture.laptop
        renamed.name = "Built-in Retina Display"
        renamed.scale = 1
        #expect(!CaptureSelection.displaysDiffer(opened, [renamed, SelectionFixture.monitor]))

        #expect(CaptureSelection.displaysDiffer(opened, [SelectionFixture.laptop]))
        #expect(CaptureSelection.displaysDiffer(opened, opened + [CaptureDisplay(id: 3, name: "TV", frame: CGRect(x: 2000, y: 0, width: 800, height: 600), scale: 1)]))
        var moved = SelectionFixture.monitor
        moved.frame.origin.x -= 10
        #expect(CaptureSelection.displaysDiffer(opened, [SelectionFixture.laptop, moved]))
        var resized = SelectionFixture.laptop
        resized.frame.size.width = 1280
        #expect(CaptureSelection.displaysDiffer(opened, [resized, SelectionFixture.monitor]))
    }

    @Test func theSoundSourcesStartAsTheCallerSaysAndNeitherIsRequired() {
        let selection = CaptureSelection(
            candidates: SelectionFixture.candidates(), pointer: CGPoint(x: 10, y: 10), capturesMicrophone: false, capturesSystemAudio: false
        )
        #expect(selection.capturesMicrophone == false)
        #expect(selection.capturesSystemAudio == false)
        #expect(selection.canRecord)
    }

    @Test func escapeCancelsInEveryState() {
        for mode in CaptureSelection.Mode.allCases {
            var selection = SelectionFixture.selection(mode)
            selection.mouseDown(at: CGPoint(x: 300, y: 300))
            selection.mouseDragged(to: CGPoint(x: 500, y: 500))
            #expect(selection.perform(.cancel) == .cancelled)
        }
    }

    @Test func returnWhileTheMouseButtonIsDownDoesNothing() {
        var selection = SelectionFixture.selection(.region)
        selection.mouseDown(at: CGPoint(x: 200, y: 200))
        selection.mouseDragged(to: CGPoint(x: 500, y: 500))
        #expect(selection.perform(.confirm) == .none)
        #expect(!selection.canRecord)
    }

    @Test func withoutDisplaysNothingCanBeRecorded() {
        let selection = CaptureSelection(candidates: CaptureCandidates(displays: []), pointer: .zero)
        #expect(selection.choice == nil)
        #expect(selection.recordBlockedReason != nil)
    }

    // MARK: Memory

    @Test func thePickerOpensInTheModeUsedLast() {
        for mode in CaptureSelection.Mode.allCases {
            #expect(SelectionFixture.selection(mode).mode == mode)
        }
    }

    @Test func theLastRectangleComesBackOnTheSameDisplay() throws {
        var first = SelectionFixture.selection(.region)
        SelectionFixture.drag(&first, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 700, y: 500))
        let remembered = first.memory
        #expect(remembered.mode == .region)
        #expect(remembered.region == CaptureSelection.RememberedRegion(displayID: 1, rect: CGRect(x: 200, y: 200, width: 500, height: 300)))

        let reopened = CaptureSelection(candidates: SelectionFixture.candidates(), memory: remembered)
        #expect(reopened.mode == .region)
        let choice = try #require(reopened.choice)
        #expect(choice.target == .region(displayID: 1, rect: CGRect(x: 200, y: 200, width: 500, height: 300)))
    }

    @Test func theLastRectangleOnTheSecondDisplayIsRestoredInItsOwnCoordinates() throws {
        // Drawn where the monitor's global x is negative.
        var first = SelectionFixture.selection(.region, pointer: CGPoint(x: -1000, y: 0))
        SelectionFixture.drag(&first, from: CGPoint(x: -1500, y: -400), to: CGPoint(x: -900, y: 0))
        let remembered = first.memory
        #expect(remembered.region == CaptureSelection.RememberedRegion(
            displayID: 2, rect: CGRect(x: 420, y: 180, width: 600, height: 400)
        ))

        let reopened = CaptureSelection(candidates: SelectionFixture.candidates(), memory: remembered)
        let rect = try #require(reopened.regionRect)
        #expect(rect == CGRect(x: -1500, y: -400, width: 600, height: 400))
    }

    @Test func theLastRectangleIsDroppedWhenItsDisplayIsGone() {
        let memory = CaptureSelection.Memory(mode: .region, region: .init(displayID: 99, rect: CGRect(x: 100, y: 100, width: 300, height: 300)))
        let selection = CaptureSelection(candidates: SelectionFixture.candidates(), memory: memory)
        #expect(selection.mode == .region)
        #expect(selection.regionRect == nil)
        #expect(selection.choice == nil)
    }

    @Test func theLastRectangleIsDroppedWhenTheDisplayNoLongerHoldsIt() {
        // The laptop is 1440 x 900: a rectangle remembered from a larger display does not fit.
        let tooWide = CaptureSelection.Memory(mode: .region, region: .init(displayID: 1, rect: CGRect(x: 1000, y: 100, width: 800, height: 300)))
        #expect(CaptureSelection(candidates: SelectionFixture.candidates(), memory: tooWide).regionRect == nil)

        let tooLow = CaptureSelection.Memory(mode: .region, region: .init(displayID: 1, rect: CGRect(x: 100, y: 700, width: 300, height: 300)))
        #expect(CaptureSelection(candidates: SelectionFixture.candidates(), memory: tooLow).regionRect == nil)

        let exactlyTheDisplay = CaptureSelection.Memory(mode: .region, region: .init(displayID: 1, rect: CGRect(x: 0, y: 0, width: 1440, height: 900)))
        #expect(CaptureSelection(candidates: SelectionFixture.candidates(), memory: exactlyTheDisplay).regionRect == CGRect(x: 0, y: 0, width: 1440, height: 900))
    }

    @Test func aRememberedRectangleThatIsTooSmallIsNotRestored() {
        let memory = CaptureSelection.Memory(mode: .region, region: .init(displayID: 1, rect: CGRect(x: 100, y: 100, width: 47, height: 300)))
        #expect(CaptureSelection(candidates: SelectionFixture.candidates(), memory: memory).regionRect == nil)
    }

    @Test func aDiscardedRectangleIsNotRemembered() {
        var selection = SelectionFixture.selection(.region)
        SelectionFixture.drag(&selection, from: CGPoint(x: 200, y: 200), to: CGPoint(x: 230, y: 230))
        #expect(selection.memory == CaptureSelection.Memory(mode: .region, region: nil))
    }

    @Test func theMemoryRoundTripsThroughJSON() throws {
        let memory = CaptureSelection.Memory(mode: .region, region: .init(displayID: 2, rect: CGRect(x: 10, y: 20, width: 300, height: 200)))
        let data = try JSONEncoder().encode(memory)
        #expect(try JSONDecoder().decode(CaptureSelection.Memory.self, from: data) == memory)
    }
}
