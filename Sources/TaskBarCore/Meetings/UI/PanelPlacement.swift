import CoreGraphics
import Foundation

/// A display, reduced to what placing the meeting panel needs. The app builds these from
/// `NSScreen`; nothing here touches AppKit, so the rules can be tested with made-up screens.
///
/// Frames use AppKit's screen coordinates: the origin is the bottom-left of the primary display and
/// y grows upwards.
public struct DisplayInfo: Sendable, Equatable, Identifiable {
    /// A stable identifier of the physical display (its UUID), not its position.
    public var id: String
    /// What the user calls it, such as "Built-in Display".
    public var name: String
    public var frame: CGRect
    /// The frame without the menu bar and the Dock.
    public var visibleFrame: CGRect
    public var isBuiltIn: Bool
    public var hasMenuBar: Bool

    public init(
        id: String,
        name: String = "Display",
        frame: CGRect,
        visibleFrame: CGRect? = nil,
        isBuiltIn: Bool = false,
        hasMenuBar: Bool = true
    ) {
        self.id = id
        self.name = name
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
        self.isBuiltIn = isBuiltIn
        self.hasMenuBar = hasMenuBar
    }
}

/// The panel's top-centre point, in unit coordinates of one display's visible frame.
///
/// Anchoring the top edge, not the origin, is what makes a change of mode grow downward from where
/// the panel hangs, and unit coordinates are what let the panel keep its relative position when it
/// moves to a display of another size.
public struct PanelAnchor: Codable, Sendable, Equatable {
    public var displayID: String
    /// 0 is the left edge of the visible frame, 1 the right edge.
    public var x: Double
    /// 0 is the top edge (just under the menu bar), 1 the bottom edge.
    public var y: Double

    public init(displayID: String, x: Double, y: Double) {
        self.displayID = displayID
        self.x = x
        self.y = y
    }
}

/// What is remembered about the panel for one display configuration.
public struct PanelLayout: Codable, Sendable, Equatable {
    public var anchor: PanelAnchor
    public var isCompact: Bool
    /// The width the user left the full panel at.
    public var width: Double
    /// The width of the compact panel, which needs more room than the full one for its row of
    /// labelled keys. Layouts saved before it existed decode with the default.
    public var compactWidth: Double
    /// The height of the full panel, kept while compact so expanding returns to it.
    public var expandedHeight: Double

    public init(
        anchor: PanelAnchor,
        isCompact: Bool,
        width: Double = Double(PanelPlacement.defaultSize.width),
        compactWidth: Double = Double(PanelPlacement.compactDefaultWidth),
        expandedHeight: Double = Double(PanelPlacement.defaultSize.height)
    ) {
        self.anchor = anchor
        self.isCompact = isCompact
        self.width = width
        self.compactWidth = compactWidth
        self.expandedHeight = expandedHeight
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        anchor = try container.decode(PanelAnchor.self, forKey: .anchor)
        isCompact = try container.decodeIfPresent(Bool.self, forKey: .isCompact) ?? false
        width = try container.decodeIfPresent(Double.self, forKey: .width) ?? Double(PanelPlacement.defaultSize.width)
        compactWidth = try container.decodeIfPresent(Double.self, forKey: .compactWidth) ?? Double(PanelPlacement.compactDefaultWidth)
        expandedHeight = try container.decodeIfPresent(Double.self, forKey: .expandedHeight) ?? Double(PanelPlacement.defaultSize.height)
    }
}

/// Where the meeting panel goes and how that is remembered across display changes.
public enum PanelPlacement {
    public static let defaultSize = CGSize(width: 400, height: 480)
    /// The compact panel's height while it shows an answer: a row of keys and, under it, the answer.
    public static let compactHeight: CGFloat = 104
    /// Before the first answer there is only the row of keys and a line saying what is going on.
    public static let compactEmptyHeight: CGFloat = 58
    /// What the one-line question field adds to the compact panel while it is open.
    public static let compactAskHeight: CGFloat = 38
    /// What a notice (a side that stopped, a line said once) adds to the compact panel.
    public static let compactNoticeHeight: CGFloat = 40
    /// Wide enough for four labelled keys, both meters, the language switch and the window
    /// buttons on one row. The full panel keeps its own width.
    public static let compactDefaultWidth: CGFloat = 560
    public static let compactMinimumWidth: CGFloat = 520
    public static let minimumSize = CGSize(width: 320, height: 240)
    public static let maximumSize = CGSize(width: 640, height: 900)

    /// The answer row always has room for this many lines, so the strip does not jump while a short
    /// answer streams in.
    public static let compactAnswerMinimumLines = 3
    /// The most lines the answer row grows to. A longer answer is cut, and says so with a chevron
    /// that opens the full panel.
    public static let compactAnswerMaximumLines = 6

    /// How tall the compact panel is: two rows once there is something to show, one before, and a
    /// third line while a question is being typed. The answer row holds as many lines of the
    /// person's panel text size (`bodyPointSize`) as the text needs, from three to six: `answerLines`
    /// is how many it takes at the strip's current width, which the caller measures.
    public static func compactHeight(
        hasAnswer: Bool,
        isAsking: Bool,
        hasNotice: Bool = false,
        bodyPointSize: CGFloat = 15,
        answerLines: Int = compactAnswerMinimumLines
    ) -> CGFloat {
        let lines = min(max(answerLines, compactAnswerMinimumLines), compactAnswerMaximumLines)
        let base = hasAnswer ? max(compactHeight, 44 + CGFloat(lines) * (bodyPointSize * 1.24).rounded(.up)) : compactEmptyHeight
        return base + (isAsking ? compactAskHeight : 0) + (hasNotice ? compactNoticeHeight : 0)
    }

    /// The lines the answer row shows for an answer that takes `neededLines`, and whether that cuts it.
    public static func compactAnswerLayout(neededLines: Int) -> (lines: Int, isCut: Bool) {
        (min(max(neededLines, compactAnswerMinimumLines), compactAnswerMaximumLines), neededLines > compactAnswerMaximumLines)
    }

    /// The gap kept under the menu bar by the default placement.
    public static let topMargin: CGFloat = 8

    /// Identifies a display configuration: the sorted display identifiers. Plugging in the same
    /// monitor again brings back the position the panel had with it.
    public static func configurationKey(for displays: [DisplayInfo]) -> String {
        displays.map(\.id).sorted().joined(separator: "|")
    }

    /// Where the panel goes the first time it is shown with this set of displays.
    ///
    /// With more than one display it goes on the built-in one (the one people do not usually
    /// share), full size, top-centre under the menu bar. With a single display it goes top-centre
    /// and compact, because that is the display a shared screen would show.
    /// `preferredDisplayID` is the user's "Keep the panel on" choice and wins when that display is
    /// connected. Nil when there are no displays at all.
    public static func defaultLayout(
        displays: [DisplayInfo],
        preferredDisplayID: String? = nil
    ) -> PanelLayout? {
        guard let display = defaultDisplay(in: displays, preferredDisplayID: preferredDisplayID) else { return nil }
        let height = max(display.visibleFrame.height, 1)
        return PanelLayout(
            anchor: PanelAnchor(displayID: display.id, x: 0.5, y: Double(topMargin / height)),
            isCompact: displays.count < 2
        )
    }

    /// The display a default placement uses.
    public static func defaultDisplay(in displays: [DisplayInfo], preferredDisplayID: String? = nil) -> DisplayInfo? {
        if let preferredDisplayID, let match = displays.first(where: { $0.id == preferredDisplayID }) { return match }
        return displays.first(where: \.isBuiltIn) ?? displays.first(where: \.hasMenuBar) ?? displays.first
    }

    /// The panel's frame for a remembered layout. A display that is no longer connected falls back
    /// to the default one at the same relative position. The result always lies inside a visible
    /// frame, shrunk when the display is too small for the size that was saved. `compactHeight` is
    /// how tall the compact panel is right now, which depends on what it shows.
    public static func frame(
        for layout: PanelLayout,
        displays: [DisplayInfo],
        compactHeight: CGFloat = PanelPlacement.compactHeight
    ) -> CGRect? {
        let display = displays.first(where: { $0.id == layout.anchor.displayID }) ?? defaultDisplay(in: displays)
        guard let display else { return nil }
        let visible = display.visibleFrame

        let lowest = layout.isCompact ? compactMinimumWidth : minimumSize.width
        let wanted = CGFloat(layout.isCompact ? layout.compactWidth : layout.width)
        let width = min(max(wanted, lowest), min(maximumSize.width, visible.width))
        let height = layout.isCompact
            ? compactHeight
            : min(max(CGFloat(layout.expandedHeight), minimumSize.height), min(maximumSize.height, visible.height))
        let centreX = visible.minX + CGFloat(layout.anchor.x) * visible.width
        let top = visible.maxY - CGFloat(layout.anchor.y) * visible.height
        return clamped(CGRect(x: centreX - width / 2, y: top - height, width: width, height: height), into: visible)
    }

    /// The layout that describes `frame` as the user left it, for remembering. `isCompact` is the
    /// mode the person has the panel in, which is what is remembered; `frameIsCompact` is whether
    /// `frame` is the compact strip, which decides which of the two widths it is the new value of
    /// (the other one comes from `previous`). The two differ while the Ready or Done card is on
    /// screen after a compact meeting: the card is as wide as the full panel, so persisting it must
    /// not overwrite the width the person gave the strip. Nil when the frame is on no display.
    public static func layout(
        for frame: CGRect,
        isCompact: Bool,
        frameIsCompact: Bool? = nil,
        expandedHeight: Double,
        previous: PanelLayout? = nil,
        displays: [DisplayInfo]
    ) -> PanelLayout? {
        guard let display = display(containing: frame, in: displays) else { return nil }
        let visible = display.visibleFrame
        guard visible.width > 0, visible.height > 0 else { return nil }
        let x = Double((frame.midX - visible.minX) / visible.width)
        let y = Double((visible.maxY - frame.maxY) / visible.height)
        let isStrip = frameIsCompact ?? isCompact
        return PanelLayout(
            anchor: PanelAnchor(displayID: display.id, x: min(max(x, 0), 1), y: min(max(y, 0), 1)),
            isCompact: isCompact,
            width: isStrip ? previous?.width ?? Double(defaultSize.width) : Double(frame.width),
            compactWidth: isStrip ? Double(frame.width) : previous?.compactWidth ?? Double(compactDefaultWidth),
            expandedHeight: expandedHeight
        )
    }

    /// The layout moved to the next display, keeping its relative position. Two displays toggle,
    /// more cycle, in left-to-right order. One display (or none) changes nothing.
    public static func moved(_ layout: PanelLayout, toNextOf displays: [DisplayInfo]) -> PanelLayout {
        let ordered = displays.sorted { lhs, rhs in
            lhs.frame.minX != rhs.frame.minX ? lhs.frame.minX < rhs.frame.minX : lhs.id < rhs.id
        }
        guard ordered.count > 1 else { return layout }
        let current = ordered.firstIndex { $0.id == layout.anchor.displayID }
            ?? defaultDisplay(in: ordered).flatMap { fallback in ordered.firstIndex { $0.id == fallback.id } }
            ?? 0
        var moved = layout
        moved.anchor.displayID = ordered[(current + 1) % ordered.count].id
        return moved
    }

    /// The display that holds the top-centre of the frame, or failing that the one it overlaps most.
    public static func display(containing frame: CGRect, in displays: [DisplayInfo]) -> DisplayInfo? {
        let topCentre = CGPoint(x: frame.midX, y: frame.maxY - 1)
        if let holder = displays.first(where: { $0.frame.contains(topCentre) }) { return holder }
        let overlaps = displays.map { display -> (DisplayInfo, CGFloat) in
            let shared = display.frame.intersection(frame)
            return (display, shared.isNull ? 0 : shared.width * shared.height)
        }
        return overlaps.filter { $0.1 > 0 }.max { $0.1 < $1.1 }?.0
    }

    /// `frame` moved (and, if it is larger than the area, shrunk) so that it lies inside `visible`.
    public static func clamped(_ frame: CGRect, into visible: CGRect) -> CGRect {
        let width = min(frame.width, visible.width)
        let height = min(frame.height, visible.height)
        let x = min(max(frame.minX, visible.minX), visible.maxX - width)
        let y = min(max(frame.minY, visible.minY), visible.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
