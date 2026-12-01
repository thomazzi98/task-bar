import Foundation

/// When a rewrite of a field's text may still be applied, and when it may still be undone. Both only
/// while the field holds exactly the text the rewrite was made from, or left behind: a field stays
/// editable while a model works and while its proposal is shown, and whatever was typed or dictated
/// in the meantime is the person's, never written over.
public enum RewriteRules {
    /// What a rewrite that can no longer be applied says, in place of applying it.
    public static let staleProposalMessage = "The text changed. Tidy up again."

    /// A rewrite that was applied: the text it replaced, and the text it wrote in its place.
    public struct Applied: Equatable, Sendable {
        public var before: String
        public var after: String

        public init(before: String, after: String) {
            self.before = before
            self.after = after
        }
    }

    /// What a field's Tidy up button is: whether it can be pressed, and what its tooltip says.
    public struct Wand: Equatable, Sendable {
        public var isEnabled: Bool
        public var help: String
    }

    /// The Tidy up button of a field. One rewrite runs at a time in the whole app, so while another
    /// field's runs this one is off and says why: a press would otherwise be ignored without a word.
    /// It is off, too, while this field is being dictated into, and while its own rewrite runs.
    public static func wand(
        style: PolishStyle, isRewritingHere: Bool, isRewritingElsewhere: Bool, isDictatingHere: Bool
    ) -> Wand {
        if isRewritingElsewhere && !isRewritingHere {
            return Wand(isEnabled: false, help: "A rewrite is running in another field. Wait for it, or cancel it there.")
        }
        let help = style == .title ? "Fix the title with a language model" : "Fix and organize the text with a language model"
        return Wand(isEnabled: !isRewritingHere && !isDictatingHere, help: help)
    }

    /// Whether a proposal made from `original` may be written into a field that holds `current`.
    public static func canApply(original: String, current: String) -> Bool {
        original == current
    }

    /// Whether the text from before `applied` may be put back into a field that holds `current`:
    /// only while the field still holds what the rewrite wrote.
    public static func canRevert(_ applied: Applied?, current: String) -> Bool {
        applied.map { $0.after == current } ?? false
    }
}
