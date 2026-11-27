import Foundation

public enum MeetingSummaryHeadings {
    /// The six level-2 headings of `summary.md`, in order, in the language the user asked for.
    public static func headings(for language: MeetingLanguage) -> [String] {
        switch language {
        case .englishUS:
            ["Summary", "Decisions", "Action items", "Open questions", "Insights and risks", "Approach and next steps"]
        case .portugueseBrazil:
            ["Resumo", "Decisões", "Itens de ação", "Perguntas em aberto", "Insights e riscos", "Abordagem e próximos passos"]
        }
    }

    /// Index of the action items heading in `headings(for:)`.
    static let actionItemsIndex = 2
}

/// One line of the "Action items" section.
public struct MeetingActionItem: Sendable, Equatable {
    /// "Me", "Ana"... nil when the line names nobody.
    public var owner: String?
    public var title: String
    /// As written, for example `2026-12-04`. Not parsed: models write dates in whatever form they like.
    public var due: String?
    /// A trailing `[mm:ss]` reference into the transcript, without the brackets.
    public var time: String?
    /// The owner is the user ("Me" or "Eu").
    public var isMine: Bool

    public init(owner: String? = nil, title: String, due: String? = nil, time: String? = nil, isMine: Bool = false) {
        self.owner = owner
        self.title = title
        self.due = due
        self.time = time
        self.isMine = isMine
    }
}

/// Reads what the summary writer produced. Models are not perfectly obedient, so everything here
/// tolerates a missing heading, a wrapping code fence, or a line that ignores the format.
public enum MeetingSummaryParser {
    /// The checkboxes under the "Action items" heading (either language), up to the next heading of
    /// the same or a higher level. Without that heading, every checkbox in the document.
    ///
    /// A line is `- [ ] **Owner**: task (due: 2026-12-04) [12:34]`; each part is optional, and a line
    /// that matches none of it becomes the title as written. A lone dash under the heading is how
    /// the writer says "nothing", and is not a checkbox, so it yields no items.
    public static func actionItems(in markdown: String) -> [MeetingActionItem] {
        let blocks = MarkdownBlockParser.parse(PolishOutput.clean(markdown))

        var scope = blocks[...]
        if let start = blocks.firstIndex(where: isActionItemsHeading) {
            guard case .heading(let level, _) = blocks[start] else { return [] }
            let after = blocks[(start + 1)...]
            let end = after.firstIndex { block in
                if case .heading(let other, _) = block { return other <= level }
                return false
            } ?? blocks.endIndex
            scope = blocks[(start + 1)..<end]
        }

        return scope.compactMap { block in
            guard case .checkbox(let text, _, _, _) = block else { return nil }
            return actionItem(from: text)
        }
    }

    /// The first thing worth showing from a summary, as one plain line cut to `limit` characters: the
    /// first paragraph under the first section heading (the document's own title does not count).
    public static func preview(of markdown: String, limit: Int = 240) -> String {
        let blocks = MarkdownBlockParser.parse(PolishOutput.clean(markdown))
        func isHeading(_ level: Int?) -> (MarkdownBlock) -> Bool {
            { block in
                guard case .heading(let found, _) = block else { return false }
                return level.map { $0 == found } ?? true
            }
        }
        let heading = blocks.firstIndex(where: isHeading(2)) ?? blocks.firstIndex(where: isHeading(nil))
        let following = blocks[(heading.map { $0 + 1 } ?? 0)...]

        for block in following {
            let text: String
            switch block {
            case .heading: return ""     // the section is empty; do not borrow the next one's text
            case .paragraph(let value):
                text = value.split(separator: "\n")
                    .map { MarkdownBlockParser.plainText(ofLine: String($0)) }
                    .joined(separator: " ")
            case .bullet(let value, _), .numbered(_, let value, _), .quote(let value), .checkbox(let value, _, _, _):
                text = MarkdownBlockParser.plainText(ofLine: value)
            case .code, .divider:
                continue
            }
            let line = MeetingTextTools.singleLine(text)
            if line.isEmpty { continue }
            if line.count <= limit { return line }
            return String(line.prefix(max(limit - 1, 0))).trimmingCharacters(in: .whitespaces) + "\u{2026}"
        }
        return ""
    }

    /// `summary.md`: a title, the date, then the writer's text with any wrapper removed.
    public static func document(title: String, startedAt: Date, timeZone: TimeZone, body: String) -> String {
        let line = MeetingTextTools.singleLine(title)
        let cleaned = PolishOutput.clean(body)
        return "# \(line.isEmpty ? "Meeting" : line)\n\n_\(MeetingTextTools.dateTime(startedAt, in: timeZone))_\n\n\(cleaned)\n"
    }

    // MARK: Private

    private static let actionItemHeadings: Set<String> = Set(
        MeetingLanguage.allCases.map {
            MeetingTextTools.folded(MeetingSummaryHeadings.headings(for: $0)[MeetingSummaryHeadings.actionItemsIndex])
        }
    )

    private static func isActionItemsHeading(_ block: MarkdownBlock) -> Bool {
        guard case .heading(let level, let text) = block, level <= 3 else { return false }
        let bare = text.trimmingCharacters(in: CharacterSet(charactersIn: "*_: ").union(.whitespaces))
        return actionItemHeadings.contains(MeetingTextTools.folded(bare))
    }

    private static func actionItem(from raw: String) -> MeetingActionItem? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }

        // The due date can sit anywhere; take it out first so a trailing time reference is then last.
        var due: String?
        if let match = firstMatch(#"\(\s*(?:due|prazo)\s*:\s*([^)]*?)\s*\)"#, in: text, caseInsensitive: true) {
            due = match.group
            text.removeSubrange(match.range)
        }
        var time: String?
        if let match = firstMatch(#"\s*\[(\d{1,2}:\d{2}(?::\d{2})?)\]\s*$"#, in: text) {
            time = match.group
            text.removeSubrange(match.range)
        }
        var owner: String?
        for pattern in [#"^\*\*([^*]+?)\*\*\s*:\s*"#, #"^\*\*([^*]+?):\s*\*\*\s*"#] {
            if let match = firstMatch(pattern, in: text) {
                owner = match.group.trimmingCharacters(in: .whitespaces)
                text.removeSubrange(match.range)
                break
            }
        }

        var title = MarkdownBlockParser.plainText(ofLine: text)
        if title.isEmpty { title = MarkdownBlockParser.plainText(ofLine: raw) }
        guard !title.isEmpty else { return nil }

        let ownerName = owner?.isEmpty == false ? owner : nil
        let isMine = ownerName.map { ["me", "eu"].contains(MeetingTextTools.folded($0)) } ?? false
        return MeetingActionItem(
            owner: ownerName,
            title: title,
            due: due?.isEmpty == false ? due : nil,
            time: time,
            isMine: isMine
        )
    }

    /// The first match of `pattern`, with the text of its first capture group.
    private static func firstMatch(
        _ pattern: String,
        in text: String,
        caseInsensitive: Bool = false
    ) -> (range: Range<String.Index>, group: String)? {
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let whole = NSRange(text.startIndex..., in: text)
        guard
            let match = expression.firstMatch(in: text, range: whole),
            let range = Range(match.range, in: text),
            let group = Range(match.range(at: 1), in: text)
        else { return nil }
        return (range, String(text[group]))
    }
}
