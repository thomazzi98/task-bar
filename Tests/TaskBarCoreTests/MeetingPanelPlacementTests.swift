import Foundation
import Testing
@testable import TaskBarCore

@Suite("Meeting panel placement")
struct MeetingPanelPlacementTests {
    /// A laptop (1440 x 900, menu bar 25 pt, Dock hidden) to the left of a monitor (2560 x 1440).
    private let builtIn = DisplayInfo(
        id: "BUILTIN", name: "Built-in Display",
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875),
        isBuiltIn: true
    )
    private let external = DisplayInfo(
        id: "EXTERNAL", name: "LG UltraFine",
        frame: CGRect(x: 1440, y: -200, width: 2560, height: 1440),
        visibleFrame: CGRect(x: 1440, y: -200, width: 2560, height: 1415)
    )

    @Test func theConfigurationKeyIgnoresOrder() {
        #expect(PanelPlacement.configurationKey(for: [external, builtIn]) == PanelPlacement.configurationKey(for: [builtIn, external]))
        #expect(PanelPlacement.configurationKey(for: [builtIn]) != PanelPlacement.configurationKey(for: [builtIn, external]))
        #expect(PanelPlacement.configurationKey(for: [external, builtIn]) == "BUILTIN|EXTERNAL")
    }

    @Test func withAnExternalDisplayThePanelStartsFullOnTheBuiltInOne() throws {
        let layout = try #require(PanelPlacement.defaultLayout(displays: [external, builtIn], startsCompact: false))
        #expect(layout.anchor.displayID == "BUILTIN")
        #expect(layout.anchor.x == 0.5)
        #expect(!layout.isCompact)

        let frame = try #require(PanelPlacement.frame(for: layout, displays: [external, builtIn]))
        #expect(frame.size == PanelPlacement.defaultSize)
        #expect(frame.midX == 720)
        // Top-centre, a few points under the menu bar.
        #expect(frame.maxY == builtIn.visibleFrame.maxY - PanelPlacement.topMargin)
    }

    @Test func onASingleDisplayThePanelStartsCompact() throws {
        let layout = try #require(PanelPlacement.defaultLayout(displays: [builtIn], startsCompact: false))
        #expect(layout.isCompact)
        let frame = try #require(PanelPlacement.frame(for: layout, displays: [builtIn]))
        #expect(frame.height == PanelPlacement.compactHeight)
        // The strip needs more room than the full panel for its labelled keys.
        #expect(frame.width == PanelPlacement.compactDefaultWidth)
    }

    @Test func theStartCompactSettingAppliesWithSeveralDisplaysToo() throws {
        let layout = try #require(PanelPlacement.defaultLayout(displays: [builtIn, external], startsCompact: true))
        #expect(layout.isCompact)
    }

    @Test func theChosenDisplayWinsWhenItIsConnectedAndIsIgnoredWhenNot() throws {
        let chosen = try #require(PanelPlacement.defaultLayout(displays: [builtIn, external], startsCompact: false, preferredDisplayID: "EXTERNAL"))
        #expect(chosen.anchor.displayID == "EXTERNAL")
        let gone = try #require(PanelPlacement.defaultLayout(displays: [builtIn, external], startsCompact: false, preferredDisplayID: "UNPLUGGED"))
        #expect(gone.anchor.displayID == "BUILTIN")
    }

    @Test func withoutABuiltInDisplayTheOneWithTheMenuBarIsUsed() throws {
        let side = DisplayInfo(id: "SIDE", frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080), hasMenuBar: false)
        let main = DisplayInfo(id: "MAIN", frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), hasMenuBar: true)
        let layout = try #require(PanelPlacement.defaultLayout(displays: [side, main], startsCompact: false))
        #expect(layout.anchor.displayID == "MAIN")
    }

    @Test func noDisplaysMeansNoPlacement() {
        #expect(PanelPlacement.defaultLayout(displays: [], startsCompact: false) == nil)
        let layout = PanelLayout(anchor: PanelAnchor(displayID: "X", x: 0.5, y: 0), isCompact: false)
        #expect(PanelPlacement.frame(for: layout, displays: []) == nil)
    }

    @Test func changingModeGrowsDownwardFromTheSameTopEdge() throws {
        var layout = PanelLayout(anchor: PanelAnchor(displayID: "BUILTIN", x: 0.3, y: 0.1), isCompact: true)
        let compact = try #require(PanelPlacement.frame(for: layout, displays: [builtIn]))
        layout.isCompact = false
        let expanded = try #require(PanelPlacement.frame(for: layout, displays: [builtIn]))
        #expect(compact.maxY == expanded.maxY)
        #expect(compact.midX == expanded.midX)
        #expect(expanded.height > compact.height)
    }

    @Test func aRememberedFrameRoundTripsThroughItsAnchor() throws {
        let frame = CGRect(x: 2000, y: 300, width: 460, height: 520)
        let layout = try #require(PanelPlacement.layout(for: frame, isCompact: false, expandedHeight: 520, displays: [builtIn, external]))
        #expect(layout.anchor.displayID == "EXTERNAL")
        #expect(layout.width == 460)
        let restored = try #require(PanelPlacement.frame(for: layout, displays: [builtIn, external]))
        #expect(abs(restored.minX - frame.minX) < 0.001)
        #expect(abs(restored.maxY - frame.maxY) < 0.001)
        #expect(restored.size == frame.size)
    }

    @Test func compactModeKeepsTheWidthAndRemembersTheFullHeight() throws {
        let compactFrame = CGRect(x: 500, y: 800, width: 520, height: PanelPlacement.compactHeight)
        let layout = try #require(PanelPlacement.layout(for: compactFrame, isCompact: true, expandedHeight: 610, displays: [builtIn]))
        let compact = try #require(PanelPlacement.frame(for: layout, displays: [builtIn]))
        #expect(compact.size == CGSize(width: 520, height: PanelPlacement.compactHeight))

        var expanded = layout
        expanded.isCompact = false
        #expect(try #require(PanelPlacement.frame(for: expanded, displays: [builtIn])).height == 610)
    }

    @Test func aFrameOnNoDisplayHasNoLayout() {
        let far = CGRect(x: 9000, y: 9000, width: 400, height: 480)
        #expect(PanelPlacement.layout(for: far, isCompact: false, expandedHeight: 480, displays: [builtIn]) == nil)
    }

    @Test func movingToTheNextDisplayKeepsTheRelativePosition() throws {
        let layout = PanelLayout(anchor: PanelAnchor(displayID: "BUILTIN", x: 0.25, y: 0.2), isCompact: false)
        let moved = PanelPlacement.moved(layout, toNextOf: [external, builtIn])
        #expect(moved.anchor.displayID == "EXTERNAL")
        #expect(moved.anchor.x == 0.25)
        #expect(moved.anchor.y == 0.2)

        // Two displays toggle.
        #expect(PanelPlacement.moved(moved, toNextOf: [external, builtIn]).anchor.displayID == "BUILTIN")

        let frame = try #require(PanelPlacement.frame(for: moved, displays: [builtIn, external]))
        #expect(external.visibleFrame.contains(frame))
    }

    @Test func moreThanTwoDisplaysCycleLeftToRight() {
        let third = DisplayInfo(id: "THIRD", frame: CGRect(x: 4000, y: 0, width: 1920, height: 1080))
        let all = [third, builtIn, external]
        var layout = PanelLayout(anchor: PanelAnchor(displayID: "BUILTIN", x: 0.5, y: 0), isCompact: false)
        var visited: [String] = []
        for _ in 0..<4 {
            layout = PanelPlacement.moved(layout, toNextOf: all)
            visited.append(layout.anchor.displayID)
        }
        #expect(visited == ["EXTERNAL", "THIRD", "BUILTIN", "EXTERNAL"])
    }

    @Test func aSingleDisplayCannotMove() {
        let layout = PanelLayout(anchor: PanelAnchor(displayID: "BUILTIN", x: 0.5, y: 0), isCompact: false)
        #expect(PanelPlacement.moved(layout, toNextOf: [builtIn]) == layout)
    }

    @Test func aDisplayThatIsGoneFallsBackToTheDefaultOne() throws {
        let layout = PanelLayout(anchor: PanelAnchor(displayID: "UNPLUGGED", x: 0.5, y: 0), isCompact: false)
        let frame = try #require(PanelPlacement.frame(for: layout, displays: [builtIn]))
        #expect(builtIn.visibleFrame.contains(frame))
    }

    @Test func aPanelLargerThanTheScreenIsShrunkToFit() throws {
        let small = DisplayInfo(id: "SMALL", frame: CGRect(x: 0, y: 0, width: 360, height: 300))
        let layout = PanelLayout(anchor: PanelAnchor(displayID: "SMALL", x: 0.5, y: 0), isCompact: false, width: 600, expandedHeight: 800)
        let frame = try #require(PanelPlacement.frame(for: layout, displays: [small]))
        #expect(small.visibleFrame.contains(frame))
        #expect(frame.width == 360)
        #expect(frame.height == 300)
    }

    @Test func savedSizesStayWithinTheLimits() throws {
        let layout = PanelLayout(anchor: PanelAnchor(displayID: "EXTERNAL", x: 0.5, y: 0.1), isCompact: false, width: 5000, expandedHeight: 5000)
        let frame = try #require(PanelPlacement.frame(for: layout, displays: [external]))
        #expect(frame.size == PanelPlacement.maximumSize)
        let tiny = PanelLayout(anchor: PanelAnchor(displayID: "EXTERNAL", x: 0.5, y: 0.1), isCompact: false, width: 10, expandedHeight: 10)
        #expect(try #require(PanelPlacement.frame(for: tiny, displays: [external])).size == PanelPlacement.minimumSize)
    }

    @Test func clampingMovesAFrameBackInsideTheVisibleArea() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 800)
        #expect(PanelPlacement.clamped(CGRect(x: 900, y: 700, width: 400, height: 300), into: visible) == CGRect(x: 600, y: 500, width: 400, height: 300))
        #expect(PanelPlacement.clamped(CGRect(x: -50, y: -50, width: 400, height: 300), into: visible) == CGRect(x: 0, y: 0, width: 400, height: 300))
        #expect(PanelPlacement.clamped(CGRect(x: 100, y: 100, width: 400, height: 300), into: visible) == CGRect(x: 100, y: 100, width: 400, height: 300))
    }

    @Test func aLayoutSurvivesBeingStoredAsJSON() throws {
        let layout = PanelLayout(anchor: PanelAnchor(displayID: "BUILTIN", x: 0.4, y: 0.05), isCompact: true, width: 480, expandedHeight: 560)
        let data = try JSONEncoder().encode(["BUILTIN|EXTERNAL": layout])
        #expect(try JSONDecoder().decode([String: PanelLayout].self, from: data)["BUILTIN|EXTERNAL"] == layout)
    }
}
