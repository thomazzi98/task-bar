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

/// A search query prepared once for a scan over many files: its words, and the same words folded
/// the way matching compares them (case and accents ignored).
public struct MeetingTextQuery: Sendable, Equatable {
    public let terms: [String]
    /// The words as the whole-file check searches for them: folded, as UTF-8.
    fileprivate let folded: [Data]
    /// The same without the characters Markdown uses to emphasise (see `MeetingTextSearch.mayContain`).
    fileprivate let unmarked: [Data]

    public init(_ query: String) {
        terms = Search.terms(in: query)
        let bytes = terms.map { Data(MeetingTextSearch.folded($0).utf8) }
        folded = bytes
        unmarked = bytes.map(MeetingTextSearch.withoutMarkers)
    }

    public var isEmpty: Bool { terms.isEmpty }
}

/// Searches what a meeting wrote to disk: `summary.md` and `transcript.md`, plain text. The history
/// only keeps a short preview of each summary, so finding something said in a meeting means reading
/// its files, which callers do off the main actor and only when someone is searching.
///
/// Most files do not have the words at all, and finding that out line by line (each line stripped of
/// its Markdown, then searched twice, ignoring case and accents) is what made a search of three
/// hundred meetings take seconds. A file is folded once and the words are looked for in the whole of
/// it first; only a file that has them is read again, line by line, to find the line to show.
public enum MeetingTextSearch {
    /// The first line of `text` that has every term, else the first line that has the first term of
    /// a query whose terms are all somewhere in the text (they were said in different lines). Nil
    /// when a term is nowhere. The heading and date line a file starts with are not looked at.
    public static func firstMatch(in text: String, terms: [String], source: MeetingContentMatch.Source) -> MeetingContentMatch? {
        firstMatch(in: text, query: MeetingTextQuery(terms.joined(separator: " ")), source: source)
    }

    /// `firstMatch(in:terms:source:)` for a query prepared once.
    public static func firstMatch(in text: String, query: MeetingTextQuery, source: MeetingContentMatch.Source) -> MeetingContentMatch? {
        guard let first = query.terms.first, mayContain(text, query: query) else { return nil }
        let terms = query.terms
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

    /// Text as matching compares it: case and accents folded away.
    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// `bytes` without `*`, `_` and the backtick: the characters Markdown's emphasis and code are
    /// written with, which a line loses before it is searched.
    fileprivate static func withoutMarkers(_ bytes: Data) -> Data {
        // A plain loop over the buffer: `filter` on `Data` is generic, and takes longer than everything
        // else the whole-file check does put together.
        var kept = [UInt8]()
        kept.reserveCapacity(bytes.count)
        bytes.withUnsafeBytes { buffer in
            for byte in buffer where byte != 0x2A && byte != 0x5F && byte != 0x60 { kept.append(byte) }
        }
        return Data(kept)
    }

    /// Whether every word of the query is somewhere in `text`, which every match needs: a line that
    /// has them all, and words said in different lines, both mean they are in the file. The file is
    /// folded once and searched as bytes. On 300 generated meetings (21 MB) a query that is nowhere
    /// took about a quarter of a second this way and about five the other, in a release build.
    ///
    /// It must never turn away a file the line pass would have matched. That pass strips Markdown's
    /// markers (`**`, `__`, backticks) from a line before it looks, so a word with one inside it
    /// (`bo**ld**`) is in the line and not in the file as written: when the file as written lacks a
    /// word it is looked at again with every `*`, `_` and backtick taken out of it and of the words,
    /// which lets through a little more than the line pass would. Wrongly letting a file through
    /// only costs the line pass.
    static func mayContain(_ text: String, query: MeetingTextQuery) -> Bool {
        let whole = Data(folded(text).utf8)
        if query.folded.allSatisfy({ whole.range(of: $0) != nil }) { return true }
        let unmarked = withoutMarkers(whole)
        return query.unmarked.allSatisfy { $0.isEmpty || unmarked.range(of: $0) != nil }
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
        match(summary: summary, transcript: transcript, query: MeetingTextQuery(query))
    }

    /// `match(summary:transcript:query:)` for a query prepared once.
    public static func match(summary: String?, transcript: String?, query: MeetingTextQuery) -> MeetingContentMatch? {
        guard !query.isEmpty else { return nil }
        if let summary, let found = firstMatch(in: summary, query: query, source: .summary) { return found }
        if let transcript, let found = firstMatch(in: transcript, query: query, source: .transcript) { return found }
        return nil
    }

    /// Reads the two files of a meeting (blocking) and looks for `query` in them.
    public static func search(folder: MeetingFolder, query: String) -> MeetingContentMatch? {
        search(folder: folder, query: MeetingTextQuery(query))
    }

    /// `search(folder:query:)` for a query prepared once, which is how a scan over every meeting
    /// asks.
    public static func search(folder: MeetingFolder, query: MeetingTextQuery) -> MeetingContentMatch? {
        guard !query.isEmpty else { return nil }
        let summary = try? String(contentsOf: folder.summaryFile, encoding: .utf8)
        let transcript = try? String(contentsOf: folder.transcriptFile, encoding: .utf8)
        return match(summary: summary, transcript: transcript, query: query)
    }

    /// Every meeting of `folders` that has the query in its summary or transcript, by the id given
    /// with its folder. It stops between meetings when the task it runs in is cancelled, with what it
    /// found so far, so the next keystroke is not made to wait for a scan nobody wants any more.
    public static func scan(
        _ folders: [(id: String, folder: MeetingFolder)],
        for query: MeetingTextQuery
    ) -> [String: MeetingContentMatch] {
        var found: [String: MeetingContentMatch] = [:]
        guard !query.isEmpty else { return found }
        for item in folders {
            if Task.isCancelled { break }
            if let match = search(folder: item.folder, query: query) { found[item.id] = match }
        }
        return found
    }

    /// `_2026-11-27 14:30_`, under a file's title.
    private static func isDateLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 2 && trimmed.hasPrefix("_") && trimmed.hasSuffix("_") && trimmed.dropFirst().first?.isNumber == true
    }
}
