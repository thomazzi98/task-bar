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

    public init(
        id: UUID = UUID(),
        action: MeetingAction,
        question: String? = nil,
        askedAt: TimeInterval,
        requestedAt: Date = Date(),
        text: String = "",
        state: State = .thinking,
        screenshotPath: String? = nil,
        model: String? = nil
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
    }

    /// Nothing more will arrive for this card.
    public var isFinished: Bool {
        switch state {
        case .thinking, .streaming: false
        case .done, .interrupted, .failed: true
        }
    }

    public var isInFlight: Bool { !isFinished }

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

    /// Folds one event of the agent's stream into the card. Events that arrive after the card has
    /// ended (a late chunk from a turn that was already interrupted) change nothing.
    public mutating func apply(_ event: MeetingAgentEvent) {
        guard !isFinished else { return }
        switch event {
        case .acknowledged, .rateLimitWarning:
            break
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
