import Foundation

/// Something the user can ask the meeting assistant for. The identifier is the `action` attribute
/// of the request block, so the assistant's instructions can refer to each by a stable name.
public enum MeetingAction: Sendable, Equatable {
    case answerLastQuestion
    case whatToSayNow
    /// Catch up on the last `minutes`, or on the whole meeting when `nil`.
    case recap(minutes: Int?)
    case explain
    case actionItemsSoFar
    /// A free-form question typed by the user.
    case question(String)
    /// A screenshot, with an optional question typed next to it.
    case screenshot(question: String?)
    case followUpEmail
    case summary

    public var identifier: String {
        switch self {
        case .answerLastQuestion: "answer_last_question"
        case .whatToSayNow: "what_to_say_now"
        case .recap: "recap"
        case .explain: "explain"
        case .actionItemsSoFar: "action_items_so_far"
        case .question: "question"
        case .screenshot: "screenshot"
        case .followUpEmail: "follow_up_email"
        case .summary: "summary"
        }
    }

    /// What the Catch up key recaps: the last few minutes, because the person who lost the thread
    /// lost it a moment ago and wants the answer short. The whole meeting is a menu item.
    public static let catchUp = MeetingAction.recap(minutes: 5)

    /// The one name an action has in every place it appears: buttons, the card's heading, the
    /// Q&A list, shortcut rows and tooltips. `assistant.md` files written before the rename keep
    /// the older wording in their headings.
    public var title: String {
        switch self {
        case .answerLastQuestion: "Answer"
        case .whatToSayNow: "Say next"
        case .recap: "Catch up"
        case .explain: "Explain"
        case .actionItemsSoFar: "Action items"
        case .question: "Question"
        case .screenshot: "Screen"
        case .followUpEmail: "Follow-up email"
        case .summary: "Summary"
        }
    }
}

/// What the user prepared for a meeting. It is sent once, as the first message of the session.
public struct MeetingContext: Sendable, Equatable {
    /// A file in the meeting's context folder. The caller decides what to inline (small text files)
    /// and what to leave for the assistant to read with its tools.
    public struct ContextFile: Sendable, Equatable {
        public var relativePath: String
        public var bytes: Int
        public var inlineText: String?

        public init(relativePath: String, bytes: Int, inlineText: String?) {
            self.relativePath = relativePath
            self.bytes = bytes
            self.inlineText = inlineText
        }

        /// The most bytes of a file that go into the opening message whole. A larger one is only
        /// named, and the assistant reads it with its tools when a question needs it.
        public static let inlineLimit = 16_000
        /// The kinds of file that are text the assistant can be handed as it is.
        public static let inlineExtensions: Set<String> = ["md", "markdown", "txt", "text", "csv", "json", "yml", "yaml", "log"]

        /// Whether a file of this kind and size is sent whole. The one rule for the app and for the
        /// developer command that measures it, so what is measured is what the product sends.
        public static func isInlined(fileExtension: String, bytes: Int) -> Bool {
            bytes <= inlineLimit && inlineExtensions.contains(fileExtension.lowercased())
        }

        /// The file at `url` as the opening message carries it: with its text when `isInlined` says
        /// so and it can be read, otherwise just named.
        public static func reading(_ url: URL, relativePath: String, bytes: Int) -> ContextFile {
            let text = isInlined(fileExtension: url.pathExtension, bytes: bytes)
                ? try? String(contentsOf: url, encoding: .utf8)
                : nil
            return ContextFile(relativePath: relativePath, bytes: bytes, inlineText: text)
        }
    }

    /// An earlier meeting this one carries on from, given as background.
    public struct PreviousMeeting: Sendable, Equatable {
        public var title: String
        public var startedAt: Date
        /// The earlier meeting's summary, without its title and date. Nil when none was written.
        public var summary: String?
        /// Where the earlier transcript is in the meeting folder, when it was carried over.
        public var transcriptPath: String?
        /// The summary of the meeting that one continued, when it too was a continuation.
        public var earlierSummaryPath: String?

        public init(
            title: String,
            startedAt: Date,
            summary: String? = nil,
            transcriptPath: String? = nil,
            earlierSummaryPath: String? = nil
        ) {
            self.title = title
            self.startedAt = startedAt
            self.summary = summary
            self.transcriptPath = transcriptPath
            self.earlierSummaryPath = earlierSummaryPath
        }
    }

    public var title: String
    public var startedAt: Date
    public var timeZone: TimeZone
    public var spokenLanguageCode: String
    public var answerLanguageCode: String
    public var userName: String
    public var userRole: String
    public var otherPartyName: String
    public var instructions: String
    /// How the user wants answers to look: bullets, more formal, longer. Rendered apart from
    /// `instructions` so the assistant can tell that it overrides its own defaults for the form.
    public var answerStyle: String
    public var glossary: String
    public var previousMeeting: PreviousMeeting?
    public var files: [ContextFile]

    public init(
        title: String = "",
        startedAt: Date,
        timeZone: TimeZone = .current,
        spokenLanguageCode: String = "",
        answerLanguageCode: String = "",
        userName: String = "",
        userRole: String = "",
        otherPartyName: String = "",
        instructions: String = "",
        answerStyle: String = "",
        glossary: String = "",
        previousMeeting: PreviousMeeting? = nil,
        files: [ContextFile] = []
    ) {
        self.title = title
        self.startedAt = startedAt
        self.timeZone = timeZone
        self.spokenLanguageCode = spokenLanguageCode
        self.answerLanguageCode = answerLanguageCode
        self.userName = userName
        self.userRole = userRole
        self.otherPartyName = otherPartyName
        self.instructions = instructions
        self.answerStyle = answerStyle
        self.glossary = glossary
        self.previousMeeting = previousMeeting
        self.files = files
    }
}

/// One thing to ask: the action, the new part of the transcript and optionally a screenshot.
public struct MeetingAgentRequest: Sendable, Equatable {
    /// A capture of the user's screen that they chose to send.
    public struct Screenshot: Sendable, Equatable {
        public var jpegData: Data
        /// Its number among the meeting's screenshots.
        public var index: Int
        /// Where it is saved, relative to the meeting folder, so the assistant can name it.
        public var relativePath: String
        /// When it was taken, counted from the start of the recording, such as `41:07`.
        public var takenAt: String

        public init(jpegData: Data, index: Int, relativePath: String, takenAt: String) {
            self.jpegData = jpegData
            self.index = index
            self.relativePath = relativePath
            self.takenAt = takenAt
        }
    }

    public var action: MeetingAction
    /// The `<transcript_update>` block, already formatted, or `nil` when nothing new was said.
    public var transcriptUpdate: String?
    public var screenshot: Screenshot?
    /// A line telling the assistant the meeting's language changed, sent with the first request
    /// after the change. Its instructions were written for the language the meeting began in.
    public var languageNote: String?
    /// A line telling a resumed conversation that the other side has a new name, sent with the
    /// first request after the rename (`Meeting.otherSideRenameNote`).
    public var renameNote: String?
    /// A note on what stopped being transcribed, or started again, since the last request
    /// (`MeetingPrompt.recordingGapNote`).
    public var gapNote: String?

    public init(
        action: MeetingAction,
        transcriptUpdate: String? = nil,
        screenshot: Screenshot? = nil,
        languageNote: String? = nil,
        renameNote: String? = nil,
        gapNote: String? = nil
    ) {
        self.action = action
        self.transcriptUpdate = transcriptUpdate
        self.screenshot = screenshot
        self.languageNote = languageNote
        self.renameNote = renameNote
        self.gapNote = gapNote
    }
}

public enum MeetingAgentEvent: Sendable, Equatable {
    /// The transcript update in this request is now part of the session, so the caller can move
    /// its cursor past it.
    case acknowledged
    /// The answer so far.
    case answer(String)
    case activity(String)
    case rateLimitWarning(resetsAt: Date?)
    case finished(text: String, usage: ClaudeTurnUsage, firstTokenLatency: TimeInterval?, duration: TimeInterval)
}

public enum MeetingAgentError: Error, Equatable, LocalizedError {
    /// The assistant did not confirm that it received the meeting context.
    case contextNotConfirmed

    public var errorDescription: String? {
        switch self {
        case .contextNotConfirmed: "Claude did not confirm that it received the meeting context."
        }
    }
}
