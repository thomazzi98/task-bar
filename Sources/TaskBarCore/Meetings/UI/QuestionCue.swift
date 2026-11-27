import Foundation

/// Spots the lines of the conversation that ask something, so the panel can point at them.
public enum QuestionCue {
    /// Quotes and spaces that may trail a question mark ("...ready?" with the closing quote).
    private static let trailing = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "\"'\u{201C}\u{201D}\u{2018}\u{2019}\u{00BB}"))

    /// True when the text ends with a question mark (once trailing quotes and spaces are ignored)
    /// and has at least three words. Two words ("Really?", "Sure, ok?") are too often an
    /// acknowledgement to be worth an accent bar.
    public static func isQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: trailing)
        guard trimmed.hasSuffix("?") else { return false }
        return trimmed.split(whereSeparator: \.isWhitespace).count >= 3
    }
}
