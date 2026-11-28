import AppKit
import TaskBarCore

/// How many lines the compact strip's answer takes at the strip's width.
///
/// The window has to know its height before SwiftUI draws the text, so the lines are counted with
/// AppKit's own text layout, in the same font and at the width the answer row really has. The
/// result is given to the strip, which draws exactly that many lines at most: when the count is a
/// little off the text is cut with an ellipsis, never drawn past the bottom of the window.
enum CompactAnswerMeasure {
    /// `CompactPanelView` pads the strip by 10 pt on each side.
    private static let sidePadding: CGFloat = 20
    /// A copy, previous or next button of the answer row (`CompactStepButton`), and the gap before them.
    private static let controlWidth: CGFloat = 24
    private static let controlGap: CGFloat = 6
    /// SwiftUI breaks lines a little differently from the measurement, and the kind in front of an
    /// answer is semibold. Measuring a few points narrower errs toward a line too many, a strip
    /// slightly taller than needed, which is harmless; a line too few would cut the end of an answer.
    private static let safetyMargin: CGFloat = 10

    /// The layout of the answer row for `card`, in a strip `panelWidth` wide. A card with no answer
    /// text (still thinking, or failed) keeps the minimum.
    static func layout(of card: AnswerCard?, cardCount: Int, pointSize: CGFloat, panelWidth: CGFloat) -> CompactAnswerLayout {
        guard let card else { return CompactAnswerLayout() }
        switch card.state {
        case .thinking, .failed:
            return CompactAnswerLayout()
        case .streaming, .done, .interrupted:
            break
        }
        // What stands beside the text: copy, and previous and next once there is more than one answer.
        let controls = (card.text.isEmpty ? 0 : 1) + (cardCount > 1 ? 2 : 0)
        let beside = controls == 0 ? 0 : controlGap + CGFloat(controls) * controlWidth
        let width = panelWidth - sidePadding - beside - safetyMargin
        let needed = neededLines(of: card.compactLine, pointSize: pointSize, width: width)
        let shown = PanelPlacement.compactAnswerLayout(neededLines: needed)
        return CompactAnswerLayout(lines: shown.lines, isCut: shown.isCut)
    }

    /// Lines `text` takes in the system font at `pointSize` when wrapped to `width`.
    static func neededLines(of text: String, pointSize: CGFloat, width: CGFloat) -> Int {
        guard width > 0, !text.isEmpty else { return 1 }
        let font = NSFont.systemFont(ofSize: pointSize)
        let bounds = (text as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let lineHeight = (font.ascender - font.descender + font.leading).rounded(.up)
        return max(1, Int((bounds.height / lineHeight).rounded()))
    }
}
