import Foundation

/// How dictated words are put into a text field: where, with which spaces, and on how many lines.
public enum DictationText {
    /// The text a field holds after words were inserted, and where its caret belongs.
    public struct Composition: Equatable, Sendable {
        public var text: String
        /// A UTF-16 offset, as `NSTextView` counts, just after what was inserted.
        public var caretOffset: Int

        public init(text: String, caretOffset: Int) {
            self.text = text
            self.caretOffset = caretOffset
        }
    }

    /// Splits `text` at a UTF-16 offset, as reported by `NSTextView`. An offset that is missing, past
    /// the end or not on a character boundary appends instead: words are never put in the middle
    /// of a character.
    public static func split(_ text: String, atUTF16Offset offset: Int?) -> (head: String, tail: String) {
        guard let offset, offset >= 0, offset < text.utf16.count,
              let index = String.Index(utf16Offset: offset, in: text).samePosition(in: text)
        else { return (text, "") }
        return (String(text[..<index]), String(text[index...]))
    }

    /// Inserts spoken text between `head` and `tail`, adding the spaces a typist would. With
    /// `singleLine` the words are joined into one line first, for a field that takes no newline.
    public static func compose(head: String, spoken: String, tail: String, singleLine: Bool = false) -> Composition {
        let trimmed = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = singleLine ? Self.singleLine(trimmed) : trimmed
        guard !words.isEmpty else { return Composition(text: head + tail, caretOffset: head.utf16.count) }

        let needsLeadingSpace = head.last.map { !$0.isWhitespace } ?? false
        let needsTrailingSpace = tail.first.map { !$0.isWhitespace && !$0.isPunctuation } ?? false
        // The caret goes after the space added before the tail, where the next word would start.
        let inserted = (needsLeadingSpace ? " " : "") + words + (needsTrailingSpace ? " " : "")
        return Composition(text: head + inserted + tail, caretOffset: head.utf16.count + inserted.utf16.count)
    }

    /// Joins lines into one, with a single space where each break was.
    public static func singleLine(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// What the microphone button of a text field says when the pointer rests on it.
public enum DictationHelp {
    /// `language` is the dictation language's name. The meeting is what the microphone is also
    /// listening to: while it records, whatever is dictated is heard by it too.
    public static func microphone(language: String, isDictating: Bool, meeting: MeetingPhase, meetingHearsMe: Bool) -> String {
        if isDictating { return "Stop dictation" }
        let base = "Dictate in \(language)"
        guard meeting == .recording || meeting == .preparing, meetingHearsMe else { return base }
        return base + ". A meeting is recording: its microphone hears this too, and its transcript will show it as “Me”."
    }

    /// The line a field shows while it is dictated into during a meeting that listens to the person:
    /// the shortcut that starts a dictation (⌘D) has no tooltip to say it. Nothing while the meeting
    /// is paused or its microphone is muted, since then nothing reaches the transcript, nor before it
    /// records or after it ended.
    public static func meetingNotice(meeting: MeetingPhase, meetingHearsMe: Bool) -> String? {
        guard meeting == .recording, meetingHearsMe else { return nil }
        return "A meeting is recording: what you dictate also goes into its transcript as yours."
    }
}
