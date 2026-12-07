import Foundation

/// Which answer the panel shows when the assistant added one by itself.
///
/// A key the person presses moves the panel to its answer: they asked for it. An answer that
/// arrives on its own must not move anyone who is reading something else, so it takes the place of
/// the newest answer and leaves an earlier one, picked with `‹ ›`, where it is.
public enum AutoAnswerFollowing {
    public struct Result: Sendable, Equatable {
        /// The card to show: the new one, or the one the person is reading.
        public var shown: UUID
        /// The new card is not the one shown, so the pager says there is a newer answer.
        public var newerAnswerWaiting: Bool
    }

    /// - Parameters:
    ///   - new: The card just added.
    ///   - shown: The card the panel is showing, or nil when it follows the newest.
    ///   - newestBefore: The newest card before this one was added.
    public static func afterAdding(_ new: UUID, shown: UUID?, newestBefore: UUID?) -> Result {
        guard let shown, shown != newestBefore else { return Result(shown: new, newerAnswerWaiting: false) }
        return Result(shown: shown, newerAnswerWaiting: true)
    }
}
