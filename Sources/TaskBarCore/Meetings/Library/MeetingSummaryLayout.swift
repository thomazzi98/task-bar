import Foundation

/// A summary taken apart for the detail screen: what comes before the action items, the heading of
/// the action items, the items as data, and what follows.
///
/// The screen draws the items itself (with the owner, a readable due date and a link to the moment
/// in the transcript, and the button that adds them to Tasks beside the heading), and draws the rest
/// as Markdown.
public struct MeetingSummaryLayout: Equatable, Sendable {
    public var before: String
    /// The heading's text, without its `#` marks. Nil when the summary has no action items section.
    public var actionHeading: String?
    public var items: [MeetingActionItem]
    /// What the action items section holds besides checkboxes, such as the dash that says "nothing".
    public var leftover: String
    public var after: String

    public init(before: String, actionHeading: String? = nil, items: [MeetingActionItem] = [], leftover: String = "", after: String = "") {
        self.before = before
        self.actionHeading = actionHeading
        self.items = items
        self.leftover = leftover
        self.after = after
    }

    /// Splits `markdown` at its action items section: from that heading to the next heading of the
    /// same or a higher level.
    public static func split(_ markdown: String) -> MeetingSummaryLayout {
        let lines = markdown.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { headingLevel(of: $0) != nil && isActionItemsHeading($0) }),
              let level = headingLevel(of: lines[start])
        else { return MeetingSummaryLayout(before: markdown) }

        let end = lines[(start + 1)...].firstIndex { headingLevel(of: $0).map { $0 <= level } ?? false } ?? lines.count
        let section = Array(lines[(start + 1)..<end])
        let leftover = section.filter { !isCheckbox($0) }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return MeetingSummaryLayout(
            before: lines[..<start].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            actionHeading: headingText(of: lines[start]),
            items: MeetingSummaryParser.actionItems(in: lines[start..<end].joined(separator: "\n")),
            leftover: leftover,
            after: lines[end...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func headingLevel(of line: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let marks = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(marks), trimmed.dropFirst(marks).first == " " else { return nil }
        return marks
    }

    private static func headingText(of line: String) -> String {
        String(line.trimmingCharacters(in: .whitespaces).drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
    }

    private static func isActionItemsHeading(_ line: String) -> Bool {
        guard let level = headingLevel(of: line), level <= 3 else { return false }
        let bare = headingText(of: line).trimmingCharacters(in: CharacterSet(charactersIn: "*_: ").union(.whitespaces))
        let titles = MeetingLanguage.allCases.map {
            MeetingTextTools.folded(MeetingSummaryHeadings.headings(for: $0)[MeetingSummaryHeadings.actionItemsIndex])
        }
        return titles.contains(MeetingTextTools.folded(bare))
    }

    private static func isCheckbox(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return ["- [ ]", "- [x]", "- [X]", "* [ ]", "* [x]"].contains { trimmed.hasPrefix($0) }
    }
}

extension MeetingSummaryParser {
    /// `body` without a first "Summary" (or "Resumo") heading: the segment above the text is already
    /// called that, so repeating it above the first paragraph says nothing.
    public static func droppingLeadingSummaryHeading(from body: String) -> String {
        var lines = body.components(separatedBy: "\n")[...]
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines = lines.dropFirst() }
        guard let first = lines.first else { return body }
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        let marks = trimmed.prefix { $0 == "#" }.count
        guard (1...3).contains(marks), trimmed.dropFirst(marks).first == " " else { return body }
        let text = String(trimmed.dropFirst(marks)).trimmingCharacters(in: CharacterSet(charactersIn: "*_: ").union(.whitespaces))
        let names = MeetingLanguage.allCases.map { MeetingTextTools.folded(MeetingSummaryHeadings.headings(for: $0)[0]) }
        guard names.contains(MeetingTextTools.folded(text)) else { return body }
        return lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// `[12:34]` in a summary or an answer: a moment of the meeting, which the screen turns into a link
/// to the transcript at that time.
public enum MeetingTimecode {
    public static let scheme = "taskbar-time"

    /// Seconds for `12:34` or `1:02:03`; nil for anything else.
    public static func seconds(from text: String) -> TimeInterval? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        return parts.compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }
    }

    /// The link a timecode becomes: `taskbar-time://jump?t=754`.
    public static func url(forSeconds seconds: TimeInterval) -> URL? {
        URL(string: "\(scheme)://jump?t=\(Int(seconds))")
    }

    /// The moment a link made by `url(forSeconds:)` points at.
    public static func seconds(of url: URL) -> TimeInterval? {
        guard url.scheme == scheme,
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "t" })?.value
        else { return nil }
        return Double(value)
    }

    /// Where `[12:34]` stands in `text`, in characters from its start, with the moment it names.
    public static func references(in text: String) -> [(offset: Int, length: Int, seconds: TimeInterval)] {
        guard let expression = try? NSRegularExpression(pattern: #"\[(\d{1,2}:\d{2}(?::\d{2})?)\]"#) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: whole).compactMap { match in
            guard let range = Range(match.range, in: text), let inner = Range(match.range(at: 1), in: text),
                  let seconds = seconds(from: String(text[inner]))
            else { return nil }
            return (text.distance(from: text.startIndex, to: range.lowerBound), text.distance(from: range.lowerBound, to: range.upperBound), seconds)
        }
    }
}

/// `2026-12-04`, as a model writes a due date, in the words of the person's own region.
public enum MeetingDueDate {
    /// "4 Dec 2026" in an English region, "4 de dez. de 2026" in a Portuguese one. What does not
    /// read as a date is shown as it was written.
    public static func display(_ written: String, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let trimmed = written.trimmingCharacters(in: .whitespaces)
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = timeZone
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: trimmed) else { return trimmed }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("d MMM yyyy")
        return formatter.string(from: date)
    }
}
