import Foundation

/// Where in a meeting's own text a search was found, for the line shown under its row.
public struct MeetingContentMatch: Equatable, Sendable {
    public enum Source: String, Sendable {
        case summary, transcript
    }

    public var source: Source
    /// The line that matched, without its Markdown, cut around the match when it is long.
    public var line: String
    /// The moment of the meeting the matched transcript line starts at, from the `[12:34]` it begins
    /// with, so a click on the result can open the transcript there. Nil for a match in the summary,
    /// and for a line with no time in front of it.
    public var time: TimeInterval?

    public init(source: Source, line: String, time: TimeInterval? = nil) {
        self.source = source
        self.line = line
        self.time = time
    }
}

/// Searches what a meeting wrote to disk: `summary.md` and `transcript.md`, plain text. The history
/// only keeps a short preview of each summary, so finding something said in a meeting means reading
/// its files, which callers do off the main actor and only when someone is searching.
public enum MeetingTextSearch {
    /// The first line of `text` that has every term, else the first line that has the first term of
    /// a query whose terms are all somewhere in the text (they were said in different lines). Nil
    /// when a term is nowhere. The heading and date line a file starts with are not looked at.
    public static func firstMatch(in text: String, terms: [String], source: MeetingContentMatch.Source) -> MeetingContentMatch? {
        guard let first = terms.first else { return nil }
        var fallback: (line: String, time: TimeInterval?)?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = MarkdownBlockParser.plainText(ofLine: String(raw))
            guard !line.isEmpty, !isDateLine(String(raw)) else { continue }
            // Only a transcript has times to open it at; a `[12:34]` in a summary is a reference, not a position.
            let time = source == .transcript ? leadingTime(of: String(raw)) : nil
            if Search.matches(line, terms) {
                return MeetingContentMatch(source: source, line: Search.snippet(of: line, around: first, radius: 60), time: time)
            }
            if fallback == nil, Search.matches(line, [first]) { fallback = (line, time) }
        }
        guard let fallback, Search.matches(text, terms) else { return nil }
        return MeetingContentMatch(
            source: source, line: Search.snippet(of: fallback.line, around: first, radius: 60), time: fallback.time
        )
    }

    /// The moment a transcript line starts at: the `[12:34]` or `[1:02:03]` it begins with, whatever
    /// emphasis or italics surround it (`_[0:45] Recording paused_` is a marker line, and a position
    /// all the same). Nil for a line without one.
    public static func leadingTime(of line: String) -> TimeInterval? {
        let text = Substring(line.trimmingCharacters(in: .whitespaces)).drop { $0 == "*" || $0 == "_" }
        guard text.first == "[", let close = text.firstIndex(of: "]") else { return nil }
        return MeetingTimecode.seconds(from: String(text[text.index(after: text.startIndex)..<close]))
    }

    /// Looks in the summary first, then the transcript.
    public static func match(summary: String?, transcript: String?, query: String) -> MeetingContentMatch? {
        let terms = Search.terms(in: query)
        guard !terms.isEmpty else { return nil }
        if let summary, let found = firstMatch(in: summary, terms: terms, source: .summary) { return found }
        if let transcript, let found = firstMatch(in: transcript, terms: terms, source: .transcript) { return found }
        return nil
    }

    /// Reads the two files of a meeting (blocking) and looks for `query` in them.
    public static func search(folder: MeetingFolder, query: String) -> MeetingContentMatch? {
        guard !Search.terms(in: query).isEmpty else { return nil }
        let summary = try? String(contentsOf: folder.summaryFile, encoding: .utf8)
        let transcript = try? String(contentsOf: folder.transcriptFile, encoding: .utf8)
        return match(summary: summary, transcript: transcript, query: query)
    }

    /// `_2026-11-27 14:30_`, under a file's title.
    private static func isDateLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 2 && trimmed.hasPrefix("_") && trimmed.hasSuffix("_") && trimmed.dropFirst().first?.isNumber == true
    }
}
