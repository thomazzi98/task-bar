import Foundation

/// Where in a meeting's own text a search was found, for the line shown under its row.
public struct MeetingContentMatch: Equatable, Sendable {
    public enum Source: String, Sendable {
        case summary, transcript
    }

    public var source: Source
    /// The line that matched, without its Markdown, cut around the match when it is long.
    public var line: String

    public init(source: Source, line: String) {
        self.source = source
        self.line = line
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
        var fallback: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = MarkdownBlockParser.plainText(ofLine: String(raw))
            guard !line.isEmpty, !isDateLine(String(raw)) else { continue }
            if Search.matches(line, terms) {
                return MeetingContentMatch(source: source, line: Search.snippet(of: line, around: first, radius: 60))
            }
            if fallback == nil, Search.matches(line, [first]) { fallback = line }
        }
        guard let fallback, Search.matches(text, terms) else { return nil }
        return MeetingContentMatch(source: source, line: Search.snippet(of: fallback, around: first, radius: 60))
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
