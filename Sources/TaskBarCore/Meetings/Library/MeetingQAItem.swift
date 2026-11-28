import Foundation

/// One question and answer as the Meetings tab lists them, whether it was asked while the
/// meeting recorded (a live `AnswerCard`), read back from `assistant.md`, or asked afterwards.
public struct MeetingQAItem: Identifiable, Sendable, Equatable {
    public var id: String
    /// Meeting time the request was made at. Nil for a question asked after the meeting, which
    /// has no moment in the recording.
    public var askedAt: TimeInterval?
    /// What was asked for: "Answer", "Catch me up", "Question"...
    public var title: String
    public var question: String?
    /// The screenshot sent with the request, relative to the meeting folder.
    public var screenshotPath: String?
    public var text: String
    public var state: AnswerCard.State

    public init(
        id: String,
        askedAt: TimeInterval?,
        title: String,
        question: String? = nil,
        screenshotPath: String? = nil,
        text: String = "",
        state: AnswerCard.State = .done
    ) {
        self.id = id
        self.askedAt = askedAt
        self.title = title
        self.question = question
        self.screenshotPath = screenshotPath
        self.text = text
        self.state = state
    }

    /// A card of the live meeting. `afterTheMeeting` drops its time: a question typed in the
    /// detail view was not asked at any point of the recording.
    public init(card: AnswerCard, afterTheMeeting: Bool = false) {
        self.init(
            id: card.id.uuidString,
            askedAt: afterTheMeeting ? nil : card.askedAt,
            title: afterTheMeeting ? "Question" : card.action.title,
            question: card.question,
            screenshotPath: card.screenshotPath,
            text: card.text,
            state: card.state
        )
    }

    /// Whether the answer is still being written.
    public var isInFlight: Bool {
        switch state {
        case .thinking, .streaming: true
        case .done, .interrupted, .failed: false
        }
    }
}

extension MeetingAssistantLog {
    /// Reads `assistant.md` back into the exchanges it records, in the order written.
    ///
    /// The file is the source of truth for a finished meeting's Q&A: it is what people and Claude
    /// Code read, and it carries everything the tab shows. A heading is only recognised in the form
    /// `entry(for:)` writes, `## [12:31] Title`, so a Markdown heading inside an answer does not
    /// split it. Text that does not follow the format is kept as the answer instead of dropped, since
    /// the file may have been edited by hand.
    public static func parse(_ markdown: String) -> [MeetingQAItem] {
        var items: [MeetingQAItem] = []
        var heading: (time: TimeInterval, title: String)?
        var body: [String] = []

        func finish() {
            guard let heading else { return }
            items.append(item(at: items.count, time: heading.time, title: heading.title, body: body))
        }

        for line in markdown.components(separatedBy: "\n") {
            if let parsed = parseHeading(line) {
                finish()
                heading = parsed
                body = []
            } else if heading != nil {
                body.append(line)
            }
        }
        finish()
        return items
    }

    /// `## [12:31] Answer` or `## [1:02:03] Catch me up`.
    private static func parseHeading(_ line: String) -> (time: TimeInterval, title: String)? {
        guard line.hasPrefix("## ["), let close = line.firstIndex(of: "]") else { return nil }
        let stamp = line[line.index(line.startIndex, offsetBy: 4)..<close]
        let parts = stamp.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return nil }
        let seconds = parts.compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }

        let title = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (seconds, title)
    }

    private static func item(at index: Int, time: TimeInterval, title: String, body: [String]) -> MeetingQAItem {
        var lines = body[...]
        func dropBlankLines() {
            while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
                lines = lines.dropFirst()
            }
        }

        dropBlankLines()
        var question: String?
        if let first = lines.first, first.hasPrefix("> ") {
            question = String(first.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            lines = lines.dropFirst()
            dropBlankLines()
        }
        var screenshot: String?
        let screenshotPrefix = "_Screenshot: "
        if let first = lines.first, first.hasPrefix(screenshotPrefix), first.hasSuffix("_") {
            screenshot = String(first.dropFirst(screenshotPrefix.count).dropLast()).trimmingCharacters(in: .whitespaces)
            lines = lines.dropFirst()
            dropBlankLines()
        }

        var text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        var state = AnswerCard.State.done
        let failurePrefix = "_The assistant could not answer: "
        let interruptedMark = "_Interrupted._"
        if text.hasPrefix(failurePrefix), text.hasSuffix("_"), !text.contains("\n") {
            state = .failed(String(text.dropFirst(failurePrefix.count).dropLast()))
            text = ""
        } else if text.hasSuffix(interruptedMark) {
            state = .interrupted
            text = String(text.dropLast(interruptedMark.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return MeetingQAItem(
            id: "qa-\(index)",
            askedAt: time,
            title: title,
            question: question?.isEmpty == false ? question : nil,
            screenshotPath: screenshot?.isEmpty == false ? screenshot : nil,
            text: text,
            state: state
        )
    }
}
