import Foundation

/// How tall the floating panel's Ready card is, from the rows that come and go on it.
///
/// The card is a window of one fixed height: nothing on it scrolls, and the person cannot drag it
/// taller. A row that is shown without room for it pushes the title or the Start button out of the
/// window, so every row that is not always there has a term here.
public enum ReadyCardHeight {
    /// The height of the card.
    /// - Parameters:
    ///   - usual: What the card takes with the rows it always has.
    ///   - screenRow: What "Also record the screen" takes. Macs before 15 cannot record the screen,
    ///     and the row is not drawn there, so it takes nothing of the window.
    ///   - extras: Rows that make the card taller by a height of their own: the preflight, the
    ///     notice that Start did nothing.
    ///   - status: How much taller the title's block is while dictation, a message or a rewrite to
    ///     accept shows under the field, as the card measured it, with the gap before that row. Zero
    ///     while there is none; a measurement below zero counts as none.
    public static func total(
        usual: Double,
        screenRow: Double,
        offersScreenRow: Bool,
        extras: Double = 0,
        status: Double = 0
    ) -> Double {
        usual + (offersScreenRow ? screenRow : 0) + extras + max(status, 0)
    }
}
