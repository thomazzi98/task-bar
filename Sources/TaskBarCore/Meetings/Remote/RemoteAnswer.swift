import Foundation

/// One answer as the phone gets it: what was asked, the answer as plain text, and how far along it
/// is. It carries no running transcript, no screenshot and no file, only the assistant's answer and
/// the question it answers, which for "Answer" is the sentence someone else said in the meeting.
public struct RemoteAnswer: Codable, Equatable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable {
        case thinking, streaming, done, interrupted, failed
    }

    public var id: String
    /// What the request is called on the Mac: "Answer", "Say next", "Catch up".
    public var kind: String
    /// The text is something to say aloud (Answer and Say next), so the page sets it apart.
    public var isSpoken: Bool
    /// What was asked, for a request that had a question: the typed one, or the one the other side
    /// asked that Answer is replying to.
    public var asked: String?
    /// When it was asked, as the meeting's clock reads it ("12:47").
    public var at: String
    public var text: String
    public var state: State
    /// What the assistant is doing besides writing ("Reading a file"). Generic: it never names one.
    public var activity: String?
    public var failure: String?
    public var notice: String?

    private enum CodingKeys: String, CodingKey {
        case id, kind, asked, at, text, state, activity, failure, notice
        case isSpoken = "spoken"
    }

    /// The longest question or answer sent. Past it the text is cut, which keeps one runaway answer
    /// from filling the phone, and a prefix stays a prefix as the text grows.
    public static let maxCharacters = 20_000

    public init(
        id: String, kind: String, isSpoken: Bool = false, asked: String? = nil, at: String = "0:00", text: String = "",
        state: State = .done, activity: String? = nil, failure: String? = nil, notice: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.isSpoken = isSpoken
        self.asked = asked
        self.at = at
        self.text = text
        self.state = state
        self.activity = activity
        self.failure = failure
        self.notice = notice
    }

    public init(card: AnswerCard) {
        id = card.id.uuidString
        kind = card.action.title
        switch card.action {
        case .answerLastQuestion, .whatToSayNow: isSpoken = true
        default: isSpoken = false
        }
        asked = card.askedQuestion.map { String($0.prefix(Self.maxCharacters)) }
        at = TranscriptMarkdown.timecode(card.askedAt)
        text = String(RemoteText.plain(card.text).prefix(Self.maxCharacters))
        switch card.state {
        case .thinking: state = .thinking
        case .streaming: state = .streaming
        case .done: state = .done
        case .interrupted: state = .interrupted
        case .failed(let message):
            state = .failed
            failure = Self.failureSentence(for: message)
        }
        activity = card.isInFlight ? card.activity : nil
        notice = card.notice
    }

    /// What a phone is told when a request failed. The Mac's own message can carry the command-line
    /// tool's words (an error, a request id, a file name), and those stay on the Mac: the phone gets
    /// one fixed sentence for each of the few cases that help the person, and a plain one for the rest.
    public static func failureSentence(for message: String) -> String {
        let text = message.lowercased()
        if text.contains("not signed in") { return "Claude Code is not signed in on the Mac." }
        if text.contains("usage limit") { return "Claude's usage limit is reached." }
        return "The assistant could not answer."
    }
}

/// An answer's Markdown as plain text for a page that shows text and nothing else: the markers
/// are gone, a list keeps its bullets, and paragraphs keep their breaks.
public enum RemoteText {
    public static func plain(_ markdown: String) -> String {
        var lines: [String] = []
        var inFence = false
        for raw in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                continue
            }
            if inFence {
                lines.append(raw)
            } else if trimmed.isEmpty || trimmed == "---" || trimmed == "***" || trimmed == "___" {
                lines.append("")
            } else {
                lines.append(line(trimmed, indent: indentLevel(of: raw)))
            }
        }

        // A run of blank lines is one, and nothing starts or ends with one.
        var collapsed: [String] = []
        for line in lines where !(line.isEmpty && (collapsed.last?.isEmpty ?? true)) { collapsed.append(line) }
        while collapsed.last?.isEmpty == true { collapsed.removeLast() }
        return collapsed.joined(separator: "\n")
    }

    private static func indentLevel(of line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2
    }

    private static func line(_ trimmed: String, indent: Int) -> String {
        var text = trimmed
        var prefix = ""

        if text.hasPrefix("#") {
            let marks = text.prefix { $0 == "#" }
            let rest = text.dropFirst(marks.count)
            if marks.count <= 6, rest.hasPrefix(" ") { text = rest.trimmingCharacters(in: .whitespaces) }
        } else if text.hasPrefix(">") {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        } else if let marker = ["- ", "* ", "+ "].first(where: { text.hasPrefix($0) }) {
            text = String(text.dropFirst(marker.count))
            if text.hasPrefix("[ ] ") {
                prefix = "\u{2610} "
                text = String(text.dropFirst(4))
            } else if text.lowercased().hasPrefix("[x] ") {
                prefix = "\u{2611} "
                text = String(text.dropFirst(4))
            } else {
                prefix = "\u{2022} "
            }
            prefix = String(repeating: "  ", count: indent) + prefix
        }

        for marker in ["**", "__", "`"] { text = text.replacingOccurrences(of: marker, with: "") }
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        return prefix + text
    }
}
