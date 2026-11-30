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

/// What the card of an "Answer" request says it answered.
public enum AskedQuestion {
    /// How much of the question the card quotes.
    public static let limit = 140

    /// The last thing the other side said: the words still being recognised when there are any,
    /// since they are newer than every finished turn, else the last finished turn of `speaker`.
    /// A long one is cut to its end, which is where the question is, at `limit` characters.
    /// Nil when they have said nothing yet.
    public static func latest(
        in turns: [SpeakerTurn],
        partial: String?,
        speaker: MeetingSpeaker = .them,
        limit: Int = AskedQuestion.limit
    ) -> String? {
        let pending = partial?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
        let text = pending.isEmpty ? turns.last(where: { $0.speaker == speaker })?.text ?? "" : pending
        return excerpt(text, limit: limit)
    }

    /// `text` as one line, no longer than `limit` characters. When it is longer, what is kept is
    /// its end, starting at a whole word and led by an ellipsis: a turn can hold fourteen seconds
    /// of speech, and the question the user is being asked is the last thing in it, not the first.
    /// Nil for a blank text.
    public static func excerpt(_ text: String, limit: Int = AskedQuestion.limit) -> String? {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !line.isEmpty else { return nil }
        guard line.count > limit else { return line }
        let keep = max(limit - 1, 1)
        let start = line.index(line.endIndex, offsetBy: -keep)
        var tail = line[start...]
        // A cut inside a word drops what is left of that word.
        if line[line.index(before: start)] != " ", let space = tail.firstIndex(of: " ") {
            tail = tail[tail.index(after: space)...]
        }
        let opening = CharacterSet.punctuationCharacters.union(.whitespaces)
        let trimmed = tail.drop { $0.unicodeScalars.allSatisfy(opening.contains) }
        return trimmed.isEmpty ? nil : "\u{2026}" + trimmed
    }
}
