import Foundation

/// One request to the meeting assistant and everything the panel shows about it: what was asked,
/// the answer as far as it has streamed, and how it ended.
///
/// The card is a value that grows by `apply(_:)`, which keeps the rules for each kind of event in
/// one tested place instead of inside the session that happens to receive them.
public struct AnswerCard: Identifiable, Sendable, Equatable {
    public enum State: Equatable, Sendable {
        /// Sent; nothing visible has come back yet.
        case thinking
        case streaming
        case done
        /// Stopped, or replaced by a newer request. The text so far is kept.
        case interrupted
        case failed(String)
    }

    public let id: UUID
    public var action: MeetingAction
    /// What the user typed, when the request had text.
    public var question: String?
    /// Meeting time (seconds since the recording started) at which it was asked.
    public var askedAt: TimeInterval
    /// When the request was sent, for the "Thinking… 6 s" counter of a slow answer.
    public var requestedAt: Date
    public var text: String
    public var state: State
    /// What the assistant is doing besides writing, such as reading a file.
    public var activity: String?
    public var usage: ClaudeTurnUsage?
    public var firstTokenLatency: TimeInterval?
    public var duration: TimeInterval?
    /// The screenshot sent with the request, relative to the meeting folder.
    public var screenshotPath: String?
    /// The model that answered: what the CLI reported once the turn ran, and until then the model it
    /// was asked of, as `MeetingModelChoice.storedValue` writes it.
    public var model: String?
    /// A line about the request that is not part of the answer, such as the usage limit being close.
    public var notice: String?
    /// The assistant asked itself, because the other side asked a question and "Answer questions
    /// automatically" is on. The card says so, and so do `assistant.md` and `turns.jsonl`.
    public var isAutomatic: Bool

    /// What the notice says when the CLI warns that the account's usage limit is near.
    public static let usageLimitNotice = "Claude's usage limit is close."

    public init(
        id: UUID = UUID(),
        action: MeetingAction,
        question: String? = nil,
        askedAt: TimeInterval,
        requestedAt: Date = Date(),
        text: String = "",
        state: State = .thinking,
        screenshotPath: String? = nil,
        model: String? = nil,
        isAutomatic: Bool = false
    ) {
        self.id = id
        self.action = action
        self.question = question
        self.askedAt = askedAt
        self.requestedAt = requestedAt
        self.text = text
        self.state = state
        self.screenshotPath = screenshotPath
        self.model = model
        self.isAutomatic = isAutomatic
    }

    /// The name of the request wherever the Q&A is listed: the action's, and "(automatic)" when
    /// the assistant answered by itself, so the record tells it apart from one the person asked for.
    public var heading: String {
        isAutomatic ? action.title + Self.automaticSuffix : action.title
    }

    /// What follows the action's name in the heading of an automatic answer.
    public static let automaticSuffix = " (automatic)"

    /// Nothing more will arrive for this card.
    public var isFinished: Bool {
        switch state {
        case .thinking, .streaming: false
        case .done, .interrupted, .failed: true
        }
    }

    public var isInFlight: Bool { !isFinished }

    /// The request ended in a way the person is waiting to see: an answer, or a failure. One that
    /// was interrupted, by a newer request or by the person, is not news. While the panel is hidden
    /// this is what puts the dot on the menu bar icon.
    public var isNewsWhenHidden: Bool {
        switch state {
        case .done, .failed: true
        case .thinking, .streaming, .interrupted: false
        }
    }

    /// The first line of the answer, for the compact panel and for previews. Markdown emphasis
    /// markers are removed, because a one-line preview has no room to render them.
    public var firstLine: String {
        guard let line = text.split(whereSeparator: \.isNewline).first(where: {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }) else { return "" }
        return String(line)
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// The answer as running text, for the compact panel, which has room for a few lines and not
    /// for Markdown: markers removed, and the lines of a list run on after each other.
    public var compactText: String {
        var result = ""
        for line in text.split(whereSeparator: \.isNewline) {
            let plain = MarkdownBlockParser.plainText(ofLine: String(line))
            guard !plain.isEmpty else { continue }
            if let last = result.last {
                result += ".?!:".contains(last) ? " " : " \u{00B7} "
            }
            result += plain
        }
        return result
    }

    /// What the compact strip's answer row starts with, so a recap or a suggestion is not taken for
    /// an answer to the question above it: the name of the request (`MeetingAction.title`), for every
    /// card but Answer, whose text is what it says it is. An Answer the assistant gave by itself starts
    /// with "Auto", since the strip has no room for the tag the full panel's card carries.
    public var compactKind: String? {
        if action == .answerLastQuestion { return isAutomatic ? "Auto" : nil }
        return action.title
    }

    /// The whole of what the strip's answer row says: the kind of request, then the answer as running
    /// text. The strip draws the kind in its own weight; this is the same text, for measuring it.
    public var compactLine: String {
        (compactKind.map { $0 + " · " } ?? "") + compactText
    }

    /// The question this card answered, for the strip row's tooltip. Nil when there was none (a
    /// recap has no question) or it was blank.
    public var askedQuestion: String? {
        let trimmed = question?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Folds one event of the agent's stream into the card. Events that arrive after the card has
    /// ended (a late chunk from a turn that was already interrupted) change nothing.
    public mutating func apply(_ event: MeetingAgentEvent) {
        guard !isFinished else { return }
        switch event {
        case .acknowledged:
            break
        case .rateLimitWarning:
            notice = Self.usageLimitNotice
        case .answer(let partial):
            // A tool turn restarts the visible text; an empty one must not blank what is shown.
            guard !partial.isEmpty else { break }
            text = partial
            state = .streaming
            activity = nil
        case .activity(let description):
            activity = description
        case .finished(let finalText, let usage, let latency, let duration):
            if !finalText.isEmpty { text = finalText }
            state = .done
            activity = nil
            self.usage = usage
            firstTokenLatency = latency
            self.duration = duration
        }
    }

    /// The request was stopped. The text so far stays, marked as interrupted.
    public mutating func interrupt() {
        guard !isFinished else { return }
        state = .interrupted
        activity = nil
    }

    public mutating func fail(_ message: String) {
        guard !isFinished else { return }
        // The CLI reports some failures twice, such as a model it cannot use: as the assistant's
        // own text, then as the turn's error. The card would show the same sentence twice.
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == message.trimmingCharacters(in: .whitespacesAndNewlines) {
            text = ""
        }
        state = .failed(message)
        activity = nil
    }
}
