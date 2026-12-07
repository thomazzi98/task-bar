import Foundation

/// Something the assistant was asked for during the meeting, as far as the trigger needs to know:
/// when, and whether the trigger itself asked.
public struct AutoAnswerRequest: Sendable, Equatable {
    /// Meeting time at which it was made.
    public var at: TimeInterval
    public var isAutomatic: Bool

    public init(at: TimeInterval, isAutomatic: Bool) {
        self.at = at
        self.isAutomatic = isAutomatic
    }
}

/// The state of the meeting around the question that is not in the transcript.
public struct AutoAnswerConditions: Sendable, Equatable {
    /// "Answer questions automatically" is on for this meeting.
    public var isEnabled: Bool
    public var isPaused: Bool
    /// An answer is being written, whoever asked for it.
    public var isAnswering: Bool
    /// The person is typing in the Ask field, or has it focused: they are asking something of their own.
    public var isTyping: Bool
    public var assistantIsAvailable: Bool

    public init(
        isEnabled: Bool = true,
        isPaused: Bool = false,
        isAnswering: Bool = false,
        isTyping: Bool = false,
        assistantIsAvailable: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.isPaused = isPaused
        self.isAnswering = isAnswering
        self.isTyping = isTyping
        self.assistantIsAvailable = assistantIsAvailable
    }
}

/// Everything one look at the meeting hands the trigger.
public struct AutoAnswerObservation: Sendable {
    /// Meeting time of the look.
    public var now: TimeInterval
    /// The conversation as the panel shows it: echo-filtered and assembled, with the turns whose
    /// echo decision is still open flagged.
    public var turns: [SpeakerTurn]
    /// The words each side is still being recognised saying.
    public var volatile: [MeetingSpeaker: String]
    /// Every request made of the assistant so far, by hand or by the trigger.
    public var requests: [AutoAnswerRequest]
    public var conditions: AutoAnswerConditions

    public init(
        now: TimeInterval,
        turns: [SpeakerTurn],
        volatile: [MeetingSpeaker: String] = [:],
        requests: [AutoAnswerRequest] = [],
        conditions: AutoAnswerConditions = AutoAnswerConditions()
    ) {
        self.now = now
        self.turns = turns
        self.volatile = volatile
        self.requests = requests
        self.conditions = conditions
    }
}

/// The question the trigger decided about.
public struct AutoAnswerQuestion: Sendable, Equatable {
    /// The sentence that asks, which can be the last of several in the turn.
    public var text: String
    public var turnID: String
    /// Meeting time the other side began saying it, as far as it can be told.
    public var startedAt: TimeInterval
    /// Meeting time the other side stopped saying it: the end of its turn.
    public var endedAt: TimeInterval

    public init(text: String, turnID: String, startedAt: TimeInterval, endedAt: TimeInterval) {
        self.text = text
        self.turnID = turnID
        self.startedAt = startedAt
        self.endedAt = endedAt
    }
}

/// Why a question that was due was not answered. Each question gets one decision, at the moment
/// it is due: one that was held back is not answered later, when the other side has moved on.
public enum AutoAnswerSkip: String, Sendable, Equatable {
    /// It waited too long for the people on the call to stop talking.
    case stale
    /// The same question was answered a moment ago.
    case repeated
    /// The person asked the assistant something themselves since the question began.
    case handledByHand
    /// An automatic answer already went to this question.
    case alreadyAnswered
    /// The person has started answering.
    case meAnswering
    case answering
    case typing
    case paused
    case assistantUnavailable
    case cooldown
}

public enum AutoAnswerDecision: Sendable, Equatable {
    /// Nothing pending, and nothing to wait for: the next change in the conversation is the next look.
    case idle(Idle)
    /// A question is waiting for the other side to finish or for a quiet moment. Look again at this
    /// meeting time, or sooner if the conversation changes.
    case wait(until: TimeInterval)
    /// Ask the assistant to answer it now.
    case fire(AutoAnswerQuestion)
    case skip(AutoAnswerSkip, AutoAnswerQuestion)

    public enum Idle: String, Sendable, Equatable {
        case disabled
        /// The other side has not asked anything, or their last words are not a question.
        case noQuestion
        /// They asked something that is not worth an answer: a greeting, a tag, a rhetorical turn.
        case notWorthAnswering
        /// It was decided already, answered or not.
        case alreadyDecided
    }
}

/// What the trigger did with a question, for the developer report and the tests.
public struct AutoAnswerEvent: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case fired
        case skipped(AutoAnswerSkip)
    }

    /// Meeting time of the decision.
    public var at: TimeInterval
    public var question: AutoAnswerQuestion
    public var outcome: Outcome

    public init(at: TimeInterval, question: AutoAnswerQuestion, outcome: Outcome) {
        self.at = at
        self.question = question
        self.outcome = outcome
    }
}

/// Decides when the assistant should answer the other side's question without being asked.
///
/// It is a pure state machine: each `evaluate` is given a look at the meeting and the meeting time
/// it was taken, and says to fire, to wait, or why not. Nothing here sleeps or reads a clock, so
/// the whole of it is tested with scripted transcripts.
///
/// How it works. The last thing "Them" said is a candidate when it is a question worth answering
/// (`AutoAnswerCue`). It is due once the recogniser has finished it (no unfinished words) and the
/// words of "Them" have stopped changing for `settleDelay`: a follow-up clause that arrives in
/// that moment restarts the wait, so the answer covers the whole question and not its first half.
/// When it is due it is decided once, against everything that says the person is already dealing
/// with it (see `AutoAnswerSkip`), and is never decided again. A question is told apart by its turn
/// and the moment the turn ended, and not by its words alone: when the second recogniser rewrites a
/// question the trigger already decided about, or one that was there before the feature was switched
/// on, it is still that question, and a rewrite of one that is still waiting is answered once, with
/// the new words.
public struct AutoAnswerTrigger: Sendable {
    public struct Options: Sendable, Equatable {
        /// How long the other side's words must stay unchanged. Long enough that the second half of
        /// a question that comes after a breath restarts it, short enough that the answer is there
        /// before the person has to reply.
        public var settleDelay: TimeInterval = 1.0
        /// The least time between two automatic answers.
        public var cooldown: TimeInterval = 20
        /// A question asked again within this time of being answered is the same question.
        public var repeatWindow: TimeInterval = 60
        /// A question that has waited this long without getting a quiet moment is dropped.
        public var maximumWait: TimeInterval = 12
        /// More words than this from the person after the question mean they are answering it.
        public var answeringWordLimit = 3
        /// What the person says within this long of the question ending may be the echo of it
        /// through a loudspeaker or an acknowledgement, and is not an answer.
        public var echoMargin: TimeInterval = 1.0
        /// How soon to look again while words are still being recognised.
        public var recheckInterval: TimeInterval = 0.4

        public init() {}
    }

    public var options: Options

    private var hasObserved = false
    /// How many words the other side has said in all, finished or not, and when that last changed.
    /// It grows with every new word, and stays put when words that were unfinished are finished as
    /// they were, so the quiet is counted from the last thing said and not from the recogniser's
    /// delay in finishing it. The same question said again in a new turn is new words.
    private var themWordCount = 0
    private var themChangedAt: TimeInterval = 0
    /// Words per turn, by turn id and the length of its text, so a look does not count them all again.
    private var counted: [String: (length: Int, words: Int)] = [:]
    /// The question that was already there when the first look was taken. Switching the feature on
    /// does not answer a question asked before.
    private var ignored: QuestionIdentity?
    private var decided: [Decision] = []
    private var lastFiredAt: TimeInterval?
    private var cached: (turnID: String, text: String, sentence: String?)?

    /// Which question a decision was about. The second recogniser rewrites a finished line a moment
    /// after the first wrote it: the turn keeps its id and its times and only its words change, so
    /// the words alone cannot say whether it is the same question. A turn that grows with a new
    /// question ends later, and one that grows with a pleasantry keeps the question's own words:
    /// either of the two is enough for it to be a new question or the same one.
    private struct QuestionIdentity: Equatable {
        var turnID: String
        /// The end of the turn in tenths of a second, so the same turn read twice is equal.
        var endTenths: Int
        /// The question's words as `AutoAnswerCue.normalizedWords` writes them.
        var words: String

        init(turn: SpeakerTurn, sentence: String) {
            turnID = turn.id
            endTenths = Int((turn.end * 10).rounded())
            words = AutoAnswerCue.normalizedWords(sentence).joined(separator: " ")
        }

        func isSameQuestion(as other: QuestionIdentity) -> Bool {
            turnID == other.turnID && (endTenths == other.endTenths || words == other.words)
        }
    }

    private struct Decision {
        var identity: QuestionIdentity
        var at: TimeInterval
        var fired: Bool
    }

    public init(options: Options = Options()) {
        self.options = options
    }

    /// Forgets what was seen, for when the feature is switched off and on again.
    public mutating func reset() {
        self = AutoAnswerTrigger(options: options)
    }

    public mutating func evaluate(_ observation: AutoAnswerObservation) -> AutoAnswerDecision {
        guard observation.conditions.isEnabled else {
            hasObserved = false
            return .idle(.disabled)
        }
        let now = observation.now
        let turn = observation.turns.last { $0.speaker == .them }
        let unfinishedThem = Self.trimmed(observation.volatile[.them])
        let unfinishedMe = Self.trimmed(observation.volatile[.me])

        let wordCount = countThemWords(observation.turns, unfinished: unfinishedThem)
        let candidate = turn.flatMap { turn in sentence(of: turn).map { (turn, $0) } }
        if !hasObserved {
            hasObserved = true
            themWordCount = wordCount
            themChangedAt = now
            ignored = candidate.map { QuestionIdentity(turn: $0.0, sentence: $0.1) }
        } else if wordCount != themWordCount {
            themWordCount = wordCount
            themChangedAt = now
        }

        guard let turn else { return .idle(.noQuestion) }
        guard let sentence = candidate?.1 else {
            return .idle(QuestionCue.isQuestion(turn.text) ? .notWorthAnswering : .noQuestion)
        }
        let identity = QuestionIdentity(turn: turn, sentence: sentence)
        if ignored.map(identity.isSameQuestion) == true || decided.contains(where: { $0.identity.isSameQuestion(as: identity) }) {
            return .idle(.alreadyDecided)
        }

        let question = AutoAnswerQuestion(
            text: sentence, turnID: turn.id, startedAt: Self.startOfQuestion(sentence, in: turn), endedAt: turn.end
        )
        if now - themChangedAt > options.maximumWait { return skip(.stale, question, identity: identity, now: now) }
        if !unfinishedThem.isEmpty { return .wait(until: now + options.recheckInterval) }
        let due = themChangedAt + options.settleDelay
        if now < due { return .wait(until: due) }
        if !unfinishedMe.isEmpty { return .wait(until: now + options.recheckInterval) }

        // Due: decided here, once.
        if decided.contains(where: { $0.fired && $0.identity.words == identity.words && now - $0.at < options.repeatWindow }) {
            return skip(.repeated, question, identity: identity, now: now)
        }
        if let request = observation.requests.first(where: { $0.at >= question.startedAt }) {
            return skip(request.isAutomatic ? .alreadyAnswered : .handledByHand, question, identity: identity, now: now)
        }
        let conditions = observation.conditions
        if personIsAnswering(observation.turns, after: turn.end) { return skip(.meAnswering, question, identity: identity, now: now) }
        if conditions.isAnswering { return skip(.answering, question, identity: identity, now: now) }
        if conditions.isTyping { return skip(.typing, question, identity: identity, now: now) }
        if conditions.isPaused { return skip(.paused, question, identity: identity, now: now) }
        if !conditions.assistantIsAvailable { return skip(.assistantUnavailable, question, identity: identity, now: now) }
        if let last = lastFiredAt, now - last < options.cooldown { return skip(.cooldown, question, identity: identity, now: now) }

        lastFiredAt = now
        remember(Decision(identity: identity, at: now, fired: true))
        return .fire(question)
    }

    // MARK: Helpers

    private mutating func skip(
        _ reason: AutoAnswerSkip, _ question: AutoAnswerQuestion, identity: QuestionIdentity, now: TimeInterval
    ) -> AutoAnswerDecision {
        remember(Decision(identity: identity, at: now, fired: false))
        return .skip(reason, question)
    }

    private mutating func remember(_ decision: Decision) {
        decided.append(decision)
        // A meeting can be hours long; what was decided long ago cannot come back.
        if decided.count > 60 { decided.removeFirst(decided.count - 60) }
    }

    private mutating func countThemWords(_ turns: [SpeakerTurn], unfinished: String) -> Int {
        var total = 0
        for turn in turns where turn.speaker == .them {
            let length = turn.text.utf8.count
            if let known = counted[turn.id], known.length == length {
                total += known.words
            } else {
                let words = turn.text.split(whereSeparator: \.isWhitespace).count
                counted[turn.id] = (length, words)
                total += words
            }
        }
        return total + unfinished.split(whereSeparator: \.isWhitespace).count
    }

    /// The question in the turn, remembered while the turn does not change: a look is taken several
    /// times a second, and the turn changes every few seconds.
    private mutating func sentence(of turn: SpeakerTurn) -> String? {
        if let cached, cached.turnID == turn.id, cached.text == turn.text { return cached.sentence }
        let sentence = AutoAnswerCue.question(in: turn.text)
        cached = (turn.id, turn.text, sentence)
        return sentence
    }

    /// The person has said more than a few words since the question ended. What they said within
    /// `echoMargin` of its end does not count: that is the echo of the question, or "yes".
    private func personIsAnswering(_ turns: [SpeakerTurn], after end: TimeInterval) -> Bool {
        let words = turns
            .filter { $0.speaker == .me && $0.end > end + options.echoMargin }
            .reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
        return words > options.answeringWordLimit
    }

    private static func trimmed(_ text: String?) -> String {
        text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Where in the turn the question begins, estimated from its length at a speaking pace: a turn
    /// can hold a long lead-in before it, and a request made during that lead-in is not an answer to
    /// the question.
    static func startOfQuestion(_ sentence: String, in turn: SpeakerTurn) -> TimeInterval {
        let words = sentence.split(whereSeparator: \.isWhitespace).count
        return max(turn.start, turn.end - (Double(words) * 0.5 + 1.0))
    }
}
