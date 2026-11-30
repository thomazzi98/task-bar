import Foundation
import Testing
@testable import TaskBarCore

/// A meeting scripted by hand: what each side has said, and a look at it at a chosen meeting time,
/// the way the recorder's snapshots would arrive.
private final class Call {
    var trigger = AutoAnswerTrigger()
    var turns: [SpeakerTurn] = []
    var volatile: [MeetingSpeaker: String] = [:]
    var requests: [AutoAnswerRequest] = []
    var conditions = AutoAnswerConditions()

    /// A call where the first look, before anyone said anything, has been taken.
    init() {
        _ = look(at: 0)
    }

    func say(_ speaker: MeetingSpeaker, _ text: String, from start: TimeInterval, to end: TimeInterval, pending: Bool = false) {
        turns.append(SpeakerTurn(
            speaker: speaker, start: start, end: end, text: text, segmentIDs: ["\(turns.count)"], isPending: pending, id: "t\(turns.count)"
        ))
    }

    /// The last turn grows, as a turn does when the same side goes on after a breath.
    func extendLastTurn(with text: String, to end: TimeInterval) {
        turns[turns.count - 1].text += " " + text
        turns[turns.count - 1].end = end
    }

    func look(at now: TimeInterval) -> AutoAnswerDecision {
        trigger.evaluate(AutoAnswerObservation(
            now: now, turns: turns, volatile: volatile, requests: requests, conditions: conditions
        ))
    }

    /// Looks every tenth of a second from `start` up to `end` and returns the first decision that is
    /// neither a wait nor idle, with its time.
    func lookUntilDecided(from start: TimeInterval, to end: TimeInterval) -> (at: TimeInterval, decision: AutoAnswerDecision)? {
        var time = start
        while time <= end + 0.0001 {
            let decision = look(at: time)
            switch decision {
            case .wait, .idle: break
            case .fire, .skip: return (time, decision)
            }
            time += 0.1
        }
        return nil
    }
}

private extension AutoAnswerDecision {
    var firedQuestion: AutoAnswerQuestion? {
        if case .fire(let question) = self { question } else { nil }
    }

    var skipReason: AutoAnswerSkip? {
        if case .skip(let reason, _) = self { reason } else { nil }
    }

    var skippedQuestion: AutoAnswerQuestion? {
        if case .skip(_, let question) = self { question } else { nil }
    }

    var isWait: Bool {
        if case .wait = self { true } else { false }
    }
}

@Suite("When the assistant answers by itself")
struct AutoAnswerTriggerTests {
    private let deadline = "What is the deadline for the delivery?"
    private let settleDelay = AutoAnswerTrigger.Options().settleDelay

    // MARK: Firing

    @Test func aQuestionIsAnsweredOnceItHasBeenQuietForTheSettleDelay() throws {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        // The recogniser delivered the finished turn at 9.4.
        #expect(call.look(at: 9.4) == .wait(until: 9.4 + settleDelay))
        #expect(call.look(at: 10.0) == .wait(until: 9.4 + settleDelay))
        let question = try #require(call.look(at: 9.4 + settleDelay).firedQuestion)
        #expect(question.text == deadline)
        #expect(question.endedAt == 9)
    }

    @Test func whileTheOtherSideStillHasUnfinishedWordsItWaits() throws {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        call.volatile[.them] = "and the budget for"
        for time in [9.4, 10.5, 11.0, 12.0] {
            #expect(call.look(at: time).isWait, "at \(time)")
        }
    }

    @Test func aFollowUpClauseWithinTheMomentRestartsTheWait() throws {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        _ = call.look(at: 9.4)
        // Before the moment is over, the other side goes on.
        call.volatile[.them] = "and also the"
        _ = call.look(at: 10.0)
        call.volatile[.them] = nil
        call.extendLastTurn(with: "And also the budget for it?", to: 11)
        #expect(call.look(at: 11.3) == .wait(until: 11.3 + settleDelay))
        let result = try #require(call.lookUntilDecided(from: 11.4, to: 14))
        let question = try #require(result.decision.firedQuestion)
        #expect(abs(result.at - (11.3 + settleDelay)) < 0.15)
        // The answer is for the newest question, which now ends the turn, and for the whole of it.
        #expect(question.text == "And also the budget for it?")
        #expect(question.endedAt == 11)
    }

    @Test func aQuestionAtTheEndOfALongTurnIsTheOneThatIsAsked() throws {
        let call = Call()
        call.say(
            .them,
            "We went through the whole rollout plan again and the staging results looked fine. Could you share the numbers for the payments endpoint?",
            from: 2, to: 16
        )
        let result = try #require(call.lookUntilDecided(from: 16.2, to: 20))
        #expect(result.decision.firedQuestion?.text == "Could you share the numbers for the payments endpoint?")
    }

    @Test func aQuestionInPortugueseIsAnsweredToo() throws {
        let call = Call()
        call.say(.them, "Então, qual é o prazo de entrega do novo endpoint?", from: 3, to: 7)
        let result = try #require(call.lookUntilDecided(from: 7.2, to: 12))
        #expect(result.decision.firedQuestion != nil)
    }

    // MARK: Not firing: the question

    @Test func aGreetingOrACheckThatTheCallWorksIsNotAnswered() {
        for text in ["Tudo bem com você?", "Can you hear me?", "Vocês estão me ouvindo bem?", "Does that make sense?", "É importante, né?"] {
            let call = Call()
            call.say(.them, text, from: 3, to: 5)
            #expect(call.look(at: 5.4) == .idle(.notWorthAnswering), "\(text)")
            #expect(call.lookUntilDecided(from: 5.5, to: 30) == nil, "\(text)")
        }
    }

    @Test func aQuestionFromMeIsNeverAnswered() {
        let call = Call()
        call.say(.me, "What is the deadline for the delivery?", from: 3, to: 6)
        #expect(call.look(at: 6.4) == .idle(.noQuestion))
        #expect(call.lookUntilDecided(from: 6.5, to: 30) == nil)
    }

    @Test func aStatementIsNotAQuestion() {
        let call = Call()
        call.say(.them, "The deadline for the delivery is next Friday.", from: 3, to: 6)
        #expect(call.look(at: 7) == .idle(.noQuestion))
    }

    @Test func aQuestionTheOtherSideMovedPastIsNotTheLastThingTheySaid() {
        let call = Call()
        call.say(.them, deadline, from: 3, to: 6)
        call.say(.me, "Friday.", from: 8, to: 9)
        call.say(.them, "Great, thanks for that.", from: 10, to: 12)
        #expect(call.look(at: 13) == .idle(.noQuestion))
    }

    @Test func aQuestionThatWasThereWhenTheFeatureWasSwitchedOnIsLeftAlone() {
        var trigger = AutoAnswerTrigger()
        let turns = [SpeakerTurn(speaker: .them, start: 3, end: 6, text: deadline, segmentIDs: ["a"], isPending: false, id: "a")]
        // The first look at all is the one that finds the question already there.
        #expect(trigger.evaluate(AutoAnswerObservation(now: 20, turns: turns)) == .idle(.alreadyDecided))
        #expect(trigger.evaluate(AutoAnswerObservation(now: 25, turns: turns)) == .idle(.alreadyDecided))
    }

    @Test func switchingItOffAndOnAgainTakesANewBaseline() {
        let call = Call()
        call.conditions.isEnabled = false
        #expect(call.look(at: 1) == .idle(.disabled))
        call.say(.them, deadline, from: 3, to: 6)
        #expect(call.look(at: 7) == .idle(.disabled))
        call.conditions.isEnabled = true
        #expect(call.look(at: 30) == .idle(.alreadyDecided))
    }

    // MARK: Not firing: the state of the meeting

    /// What the trigger decides about `deadline` when it comes due, after `change` set the scene.
    private func decision(whenDueWith change: (Call) -> Void) throws -> AutoAnswerDecision {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        change(call)
        return try #require(call.lookUntilDecided(from: 9.4, to: 20)).decision
    }

    @Test func whileAnAnswerIsBeingWrittenItDoesNotFire() throws {
        #expect(try decision { $0.conditions.isAnswering = true }.skipReason == .answering)
    }

    @Test func whileThePersonTypesInTheAskFieldItDoesNotFire() throws {
        #expect(try decision { $0.conditions.isTyping = true }.skipReason == .typing)
    }

    @Test func whileTheMeetingIsPausedItDoesNotFire() throws {
        #expect(try decision { $0.conditions.isPaused = true }.skipReason == .paused)
    }

    @Test func withoutAnAssistantItDoesNotFire() throws {
        #expect(try decision { $0.conditions.assistantIsAvailable = false }.skipReason == .assistantUnavailable)
    }

    @Test func aRequestTheUserMadeSinceTheQuestionBeganIsTheirOwnAnswer() throws {
        // Answer pressed while the question was still being said.
        #expect(try decision { $0.requests = [AutoAnswerRequest(at: 8.5, isAutomatic: false)] }.skipReason == .handledByHand)
    }

    @Test func aRequestFromBeforeTheQuestionDoesNotCount() throws {
        #expect(try decision { $0.requests = [AutoAnswerRequest(at: 2, isAutomatic: false)] }.firedQuestion != nil)
    }

    @Test func aRequestMadeDuringALongLeadInIsNotAnAnswerToTheQuestionAfterIt() throws {
        let call = Call()
        call.say(
            .them,
            "We went through the whole rollout plan again and the staging results looked fine and the dashboards are green. Could you share the numbers for the payments endpoint?",
            from: 2, to: 20
        )
        call.requests = [AutoAnswerRequest(at: 8, isAutomatic: false)]
        let result = try #require(call.lookUntilDecided(from: 20.2, to: 25))
        #expect(result.decision.firedQuestion != nil)
    }

    @Test func anAutomaticAnswerAlreadyGivenToTheQuestionIsNotGivenAgain() throws {
        #expect(try decision { $0.requests = [AutoAnswerRequest(at: 9.2, isAutomatic: true)] }.skipReason == .alreadyAnswered)
    }

    // MARK: Not firing: the person is answering

    @Test func whenTheUserAlreadyStartedAnsweringItDoesNotFire() throws {
        #expect(try decision { $0.say(.me, "I think it should be Friday, maybe Monday", from: 10.5, to: 14) }.skipReason == .meAnswering)
    }

    @Test func aYesFromTheUserIsNotAnAnswer() throws {
        #expect(try decision { $0.say(.me, "Yes, sure", from: 10.5, to: 11.5) }.firedQuestion != nil)
    }

    @Test func theEchoOfTheQuestionInTheMicrophoneIsNotTheUserAnswering() throws {
        // A loudspeaker: the microphone writes the question again, ending with it, and the echo
        // filter has not hidden it yet.
        let result = try decision { $0.say(.me, "what is the deadline for the delivery", from: 6.2, to: 9.4, pending: true) }
        #expect(result.firedQuestion != nil)
    }

    @Test func aPendingLineOfTheUserAfterTheQuestionCountsLikeAnyOther() throws {
        let result = try decision { $0.say(.me, "Let me look at that for a second", from: 10.4, to: 12.5, pending: true) }
        #expect(result.skipReason == .meAnswering)
    }

    @Test func whileTheUserIsMidSentenceItWaitsForTheRecogniserToFinishIt() throws {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        call.volatile[.me] = "let me see"
        #expect(call.look(at: 10.5).isWait)
        // What they said turns out to be a single word.
        call.volatile[.me] = nil
        call.say(.me, "Hmm.", from: 10.6, to: 11)
        #expect(call.look(at: 11.6).firedQuestion != nil)
    }

    @Test func aQuestionThatCannotGetAQuietMomentIsDropped() {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        call.volatile[.me] = "let me think about it"
        _ = call.look(at: 9.4)
        let result = call.look(at: 9.4 + AutoAnswerTrigger.Options().maximumWait + 0.5)
        #expect(result.skipReason == .stale)
    }

    // MARK: Rate and repetition

    @Test func aSecondQuestionInsideTheCooldownIsNotAnswered() throws {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        let first = try #require(call.lookUntilDecided(from: 9.4, to: 20))
        #expect(first.decision.firedQuestion != nil)
        // The answer is long over, and another question follows a few seconds later.
        call.requests = [AutoAnswerRequest(at: first.at, isAutomatic: true)]
        call.say(.them, "And who owns the rollback plan if it fails?", from: 16, to: 19)
        let second = try #require(call.lookUntilDecided(from: 19.2, to: 25))
        #expect(second.decision.skipReason == .cooldown)
        #expect(second.decision.skippedQuestion?.text == "And who owns the rollback plan if it fails?")
    }

    @Test func aQuestionAfterTheCooldownIsAnswered() throws {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        let first = try #require(call.lookUntilDecided(from: 9.4, to: 20))
        call.requests = [AutoAnswerRequest(at: first.at, isAutomatic: true)]
        let later = first.at + AutoAnswerTrigger.Options().cooldown + 5
        call.say(.them, "And who owns the rollback plan if it fails?", from: later, to: later + 3)
        let second = try #require(call.lookUntilDecided(from: later + 3.2, to: later + 10))
        #expect(second.decision.firedQuestion != nil)
    }

    @Test func aQuestionHeldBackByTheCooldownIsNotAnsweredWhenTheCooldownEnds() throws {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        let first = try #require(call.lookUntilDecided(from: 9.4, to: 20))
        call.requests = [AutoAnswerRequest(at: first.at, isAutomatic: true)]
        call.say(.them, "And who owns the rollback plan if it fails?", from: 16, to: 19)
        _ = try #require(call.lookUntilDecided(from: 19.2, to: 25))
        // It is decided: asking the trigger again, long after, still says nothing.
        call.requests = []
        #expect(call.look(at: 60) == .idle(.alreadyDecided))
    }

    @Test func theSameLineIsNeverDecidedTwice() throws {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        _ = try #require(call.lookUntilDecided(from: 9.4, to: 20))
        #expect(call.look(at: 40) == .idle(.alreadyDecided))
        #expect(call.look(at: 41) == .idle(.alreadyDecided))
    }

    @Test func theSameQuestionRepeatedRightAfterIsNotAnsweredAgain() throws {
        let call = Call()
        call.trigger.options.cooldown = 5
        call.say(.them, deadline, from: 6, to: 9)
        let first = try #require(call.lookUntilDecided(from: 9.4, to: 20))
        call.requests = [AutoAnswerRequest(at: first.at, isAutomatic: true)]
        call.say(.me, "Friday.", from: 14, to: 15)
        // Asked again, past the cooldown but within the minute.
        call.say(.them, "What is the deadline for the delivery?", from: 30, to: 33)
        let second = try #require(call.lookUntilDecided(from: 33.2, to: 40))
        #expect(second.decision.skipReason == .repeated)
    }

    @Test func theSameQuestionMuchLaterIsAnsweredAgain() throws {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        let first = try #require(call.lookUntilDecided(from: 9.4, to: 20))
        call.requests = [AutoAnswerRequest(at: first.at, isAutomatic: true)]
        let later = first.at + AutoAnswerTrigger.Options().repeatWindow + 30
        call.say(.them, deadline, from: later, to: later + 3)
        let second = try #require(call.lookUntilDecided(from: later + 3.2, to: later + 10))
        #expect(second.decision.firedQuestion != nil)
    }

    @Test func aManualAnswerWhileTheTriggerWaitsCancelsIt() throws {
        let call = Call()
        call.say(.them, deadline, from: 6, to: 9)
        #expect(call.look(at: 9.4).isWait)
        // Answer pressed in the middle of the wait.
        call.requests = [AutoAnswerRequest(at: 9.8, isAutomatic: false)]
        let result = try #require(call.lookUntilDecided(from: 9.9, to: 15))
        #expect(result.decision.skipReason == .handledByHand)
    }

    @Test func eachSkipComesWithItsQuestion() throws {
        let call = Call()
        call.conditions.isTyping = true
        call.say(.them, deadline, from: 6, to: 9)
        let result = try #require(call.lookUntilDecided(from: 9.4, to: 20))
        #expect(result.decision.skipReason == .typing)
        #expect(result.decision.skippedQuestion?.text == deadline)
        #expect(result.decision.skippedQuestion?.turnID == "t0")
    }

    @Test func wordsThatOnlyChangeInPunctuationDoNotRestartTheWait() {
        let call = Call()
        call.volatile[.them] = "what is the deadline for the delivery"
        _ = call.look(at: 9.0)
        // The recogniser finishes it: the same words, now with capitals and the question mark.
        call.volatile[.them] = nil
        call.say(.them, deadline, from: 6, to: 9)
        // The words are those of the first look at the call, which was 9.0 when the volatile text began.
        #expect(call.look(at: 9.1) == .wait(until: 9.0 + settleDelay))
    }

    @Test func aLookAtTheSameTurnIsCheapAndGivesTheSameAnswer() {
        let call = Call()
        call.say(.them, "Can you hear me?", from: 3, to: 5)
        for step in 0..<50 { #expect(call.look(at: 5.2 + Double(step) * 0.25) == .idle(.notWorthAnswering)) }
    }
}

@Suite("Where the panel looks when an answer arrives by itself")
struct AutoAnswerFollowingTests {
    private let older = UUID()
    private let newest = UUID()
    private let arriving = UUID()

    @Test func aPanelFollowingTheNewestMovesToTheNewOne() {
        let result = AutoAnswerFollowing.afterAdding(arriving, shown: nil, newestBefore: newest)
        #expect(result == AutoAnswerFollowing.Result(shown: arriving, newerAnswerWaiting: false))
    }

    @Test func aPanelOnTheNewestCardMovesToTheNewOne() {
        let result = AutoAnswerFollowing.afterAdding(arriving, shown: newest, newestBefore: newest)
        #expect(result == AutoAnswerFollowing.Result(shown: arriving, newerAnswerWaiting: false))
    }

    @Test func aPanelOnAnEarlierAnswerStaysWhereItIs() {
        let result = AutoAnswerFollowing.afterAdding(arriving, shown: older, newestBefore: newest)
        #expect(result == AutoAnswerFollowing.Result(shown: older, newerAnswerWaiting: true))
    }

    @Test func theFirstAnswerOfAMeetingIsShown() {
        let result = AutoAnswerFollowing.afterAdding(arriving, shown: nil, newestBefore: nil)
        #expect(result.shown == arriving)
    }
}

@Suite("Automatic answers in the meeting's records")
struct AutoAnswerRecordTests {
    private func card(automatic: Bool) -> AnswerCard {
        var card = AnswerCard(
            action: .answerLastQuestion, question: "What is the deadline?", askedAt: 751, text: "Friday.", state: .done, isAutomatic: automatic
        )
        card.usage = ClaudeTurnUsage(inputTokens: 10, outputTokens: 4, cacheReadTokens: 3000, cacheWriteTokens: 0, costUSD: 0.002)
        return card
    }

    @Test func anAutomaticAnswerSaysSoInAssistantMd() {
        let entry = MeetingAssistantLog.entry(for: card(automatic: true))
        #expect(entry.contains("## [12:31] Answer (automatic)"))
        #expect(!MeetingAssistantLog.entry(for: card(automatic: false)).contains("automatic"))
    }

    @Test func theHistoryReadsTheMarkBack() throws {
        let markdown = MeetingAssistantLog.fileHeader + MeetingAssistantLog.entry(for: card(automatic: true))
        let item = try #require(MeetingAssistantLog.parse(markdown).first)
        #expect(item.title == "Answer (automatic)")
        #expect(item.question == "What is the deadline?")
        #expect(item.text == "Friday.")
        #expect(MeetingQAItem(card: card(automatic: true)).title == "Answer (automatic)")
        #expect(MeetingQAItem(card: card(automatic: false)).title == "Answer")
    }

    @Test func theTurnLineMarksItWithoutAnyText() throws {
        let line = MeetingAssistantLog.turnLine(for: card(automatic: true))
        let object = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(object["automatic"] as? Bool == true)
        #expect(!line.contains("deadline"))
        let manual = try #require(JSONSerialization.jsonObject(with: Data(MeetingAssistantLog.turnLine(for: card(automatic: false)).utf8)) as? [String: Any])
        #expect(manual["automatic"] == nil)
    }

    @Test func aCardIsManualUnlessSaidOtherwise() {
        #expect(!AnswerCard(action: .answerLastQuestion, askedAt: 1).isAutomatic)
        #expect(AnswerCard(action: .answerLastQuestion, askedAt: 1).heading == "Answer")
    }

    @Test func theStripStartsAnAutomaticAnswerWithAutoAndLeavesTheOthersAlone() {
        #expect(card(automatic: true).compactKind == "Auto")
        #expect(card(automatic: true).compactLine == "Auto \u{00B7} Friday.")
        #expect(card(automatic: false).compactKind == nil)
        #expect(card(automatic: false).compactLine == "Friday.")
        // Only an Answer is ever automatic, so the other kinds keep their own names.
        #expect(AnswerCard(action: .catchUp, askedAt: 1, isAutomatic: false).compactKind == "Catch up")
    }
}

@Suite("Presets and the automatic answers switch")
struct AutoAnswerPresetTests {
    @Test func aPresetDoesNotAnswerByItselfUnlessItSaysSo() {
        #expect(MeetingPreset().answersQuestionsAutomatically == false)
    }

    @Test func theSwitchSurvivesASaveAndALoad() throws {
        let preset = MeetingPreset(name: "Client call", answersQuestionsAutomatically: true)
        let data = try JSONEncoder().encode(MeetingPresetsDocument(presets: [preset]))
        let loaded = try JSONDecoder().decode(MeetingPresetsDocument.self, from: data)
        #expect(loaded.presets.first?.answersQuestionsAutomatically == true)
    }

    @Test func aFileWrittenBeforeTheSwitchExistedStillLoadsWithItOff() throws {
        let json = #"{"presets":[{"name":"Old","allowsWebSearch":true}]}"#
        let loaded = try JSONDecoder().decode(MeetingPresetsDocument.self, from: Data(json.utf8))
        let preset = try #require(loaded.presets.first)
        #expect(preset.allowsWebSearch)
        #expect(!preset.answersQuestionsAutomatically)
    }

    @Test func anUnreadableValueMeansOffAndNeverOn() throws {
        let json = #"{"presets":[{"name":"X","answersQuestionsAutomatically":"yes please"}]}"#
        let loaded = try JSONDecoder().decode(MeetingPresetsDocument.self, from: Data(json.utf8))
        #expect(loaded.presets.first?.answersQuestionsAutomatically == false)
    }
}
