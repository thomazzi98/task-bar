import Foundation

/// Small text helpers shared by the files the meeting feature writes.
enum MeetingTextTools {
    /// One line: every run of whitespace, line breaks included, becomes a single space.
    static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Replaces `<` and `>` with look-alikes. Words from a meeting are material for a model, and
    /// this keeps anything said aloud (or shown on a slide) from closing or opening a tag around it.
    static func escapingAngleBrackets(_ text: String) -> String {
        text.replacingOccurrences(of: "<", with: "\u{2039}")
            .replacingOccurrences(of: ">", with: "\u{203A}")
    }

    /// `2026-11-27 14:30`, in the given time zone. Always the Gregorian calendar and POSIX digits,
    /// whatever the user's regional settings are.
    static func dateTime(_ date: Date, in timeZone: TimeZone) -> String {
        format(date, "yyyy-MM-dd HH:mm", in: timeZone)
    }

    static func format(_ date: Date, _ pattern: String, in timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// Lowercase with diacritics removed, for comparing headings and names loosely.
    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
