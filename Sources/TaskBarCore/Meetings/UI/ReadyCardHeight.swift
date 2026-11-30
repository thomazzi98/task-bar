import Foundation

/// How tall the floating panel's Ready card is, from the rows that come and go on it.
///
/// The card is a window of one fixed height: nothing on it scrolls, and the person cannot drag it
/// taller. A row that is shown without room for it pushes the title or the Start button out of the
/// window, so every row that is not always there has a term here.
public enum ReadyCardHeight {
    /// The gap the card's stack leaves between one row and the next.
    public static let rowSpacing: Double = 10

    /// The height of the card.
    /// - Parameters:
    ///   - usual: What the card takes with the rows it always has.
    ///   - screenRow: What "Also record the screen" takes. Macs before 15 cannot record the screen,
    ///     and the row is not drawn there, so it takes nothing of the window.
    ///   - extras: Rows that make the card taller by a height of their own: the preflight, the
    ///     notice that Start did nothing.
    ///   - status: The measured height of what dictation or "Tidy up" says under the title.
    public static func total(
        usual: Double,
        screenRow: Double,
        offersScreenRow: Bool,
        extras: Double = 0,
        status: Double = 0
    ) -> Double {
        usual + (offersScreenRow ? screenRow : 0) + extras + statusTerm(measured: status)
    }

    /// What a status under the title adds: its own height and the gap before it. Nothing when it is
    /// not shown, because the stack leaves no gap around a row that is not there.
    public static func statusTerm(measured: Double) -> Double {
        measured > 0 ? measured + rowSpacing : 0
    }
}
