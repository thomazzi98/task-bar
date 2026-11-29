import CoreGraphics
import Foundation

// Region mode: drawing a rectangle, then moving and resizing it. Everything is rounded to whole
// points: the size shown beside the rectangle is the size recorded, and a rectangle on whole points
// is on whole pixels at any scale, which video encoders prefer.

extension CaptureSelection {
    /// The handle of `rect` that a press at `point` grabs, if any. Corners win where two edges meet.
    static func handle(at point: CGPoint, of rect: CGRect) -> Handle? {
        // Inclusive on every side: `CGRect.contains` leaves out the far edges, which would make the
        // right and bottom grab zones one point thinner than the left and top.
        guard point.x >= rect.minX - grabSlop, point.x <= rect.maxX + grabSlop,
              point.y >= rect.minY - grabSlop, point.y <= rect.maxY + grabSlop
        else { return nil }
        let toLeft = abs(point.x - rect.minX)
        let toRight = abs(point.x - rect.maxX)
        let toTop = abs(point.y - rect.minY)
        let toBottom = abs(point.y - rect.maxY)
        let horizontal: Int = min(toLeft, toRight) <= grabSlop ? (toLeft <= toRight ? -1 : 1) : 0
        let vertical: Int = min(toTop, toBottom) <= grabSlop ? (toTop <= toBottom ? -1 : 1) : 0
        switch (horizontal, vertical) {
        case (-1, -1): return .topLeft
        case (1, -1): return .topRight
        case (-1, 1): return .bottomLeft
        case (1, 1): return .bottomRight
        case (-1, 0): return .left
        case (1, 0): return .right
        case (0, -1): return .top
        case (0, 1): return .bottom
        default: return nil
        }
    }

    /// Where a handle is drawn: the corners, and the middles of the edges.
    static func position(of handle: Handle, on rect: CGRect) -> CGPoint {
        let x: CGFloat = handle.movesLeftEdge ? rect.minX : handle.movesRightEdge ? rect.maxX : rect.midX
        let y: CGFloat = handle.movesTopEdge ? rect.minY : handle.movesBottomEdge ? rect.maxY : rect.midY
        return CGPoint(x: x, y: y)
    }

    mutating func beginRegionGesture(at point: CGPoint) {
        if let region, region.isUsable {
            if let handle = Self.handle(at: point, of: region.rect) {
                gesture = .resize(handle, origin: point, startRect: region.rect)
                return
            }
            if region.rect.contains(point) {
                gesture = .move(origin: point, startRect: region.rect)
                return
            }
        }
        // Outside the rectangle, or without one: a new rectangle, on the display where it starts.
        guard let display = ScreenCoordinates.display(at: point, in: candidates.displays) else { return }
        gesture = .draw(displayID: display.id, anchor: Self.rounded(point), hasMoved: false)
    }

    mutating func continueRegionGesture(to point: CGPoint) {
        switch gesture {
        case .draw(let displayID, let anchor, let hasMoved):
            guard let display = candidates.displays.first(where: { $0.id == displayID }) else { return }
            guard hasMoved || Self.distance(anchor, point) > Self.clickSlop else { return }
            gesture = .draw(displayID: displayID, anchor: anchor, hasMoved: true)
            region = Region(displayID: displayID, rect: Self.drawn(from: anchor, to: point, inside: display.frame))
        case .move(let origin, let startRect):
            guard let region, let display = candidates.displays.first(where: { $0.id == region.displayID }) else { return }
            let target = Self.rounded(CGPoint(x: startRect.minX + point.x - origin.x, y: startRect.minY + point.y - origin.y))
            self.region?.rect = Self.moved(CGRect(origin: target, size: startRect.size), inside: display.frame)
        case .resize(let handle, let origin, let startRect):
            guard let region, let display = candidates.displays.first(where: { $0.id == region.displayID }) else { return }
            self.region?.rect = Self.resized(
                startRect, by: handle, dx: point.x - origin.x, dy: point.y - origin.y, inside: display.frame
            )
        case .press, nil:
            break
        }
    }

    mutating func nudgeRegion(dx: Int, dy: Int, isLarge: Bool) {
        guard mode == .region, gesture == nil, let region, region.isUsable,
              let display = candidates.displays.first(where: { $0.id == region.displayID })
        else { return }
        let step: CGFloat = isLarge ? 10 : 1
        let target = region.rect.offsetBy(dx: CGFloat(dx) * step, dy: CGFloat(dy) * step)
        self.region?.rect = Self.moved(target, inside: display.frame)
    }

    /// The rectangle between where a drag began and where it is, kept inside the display it began on.
    /// The press itself can be a hair outside it, on the far edge, which `CGRect.contains` leaves out.
    static func drawn(from anchor: CGPoint, to point: CGPoint, inside bounds: CGRect) -> CGRect {
        func inside(_ p: CGPoint) -> CGPoint {
            rounded(CGPoint(x: max(bounds.minX, min(p.x, bounds.maxX)), y: max(bounds.minY, min(p.y, bounds.maxY))))
        }
        let start = inside(anchor)
        let end = inside(point)
        return CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(start.x - end.x), height: abs(start.y - end.y)
        )
    }

    /// `startRect` with the edges `handle` moves shifted by `dx` and `dy`. Those edges stop at the
    /// display and at the smallest size, and the others stay where they were.
    static func resized(_ startRect: CGRect, by handle: Handle, dx: CGFloat, dy: CGFloat, inside bounds: CGRect) -> CGRect {
        var minX = startRect.minX
        var maxX = startRect.maxX
        var minY = startRect.minY
        var maxY = startRect.maxY
        let side = minimumRegionSide
        if handle.movesLeftEdge { minX = min(max(startRect.minX + dx, bounds.minX), startRect.maxX - side) }
        if handle.movesRightEdge { maxX = max(min(startRect.maxX + dx, bounds.maxX), startRect.minX + side) }
        if handle.movesTopEdge { minY = min(max(startRect.minY + dy, bounds.minY), startRect.maxY - side) }
        if handle.movesBottomEdge { maxY = max(min(startRect.maxY + dy, bounds.maxY), startRect.minY + side) }
        minX = minX.rounded()
        maxX = maxX.rounded()
        minY = minY.rounded()
        maxY = maxY.rounded()
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
