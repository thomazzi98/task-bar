import Foundation
import Testing
@testable import TaskBarCore

/// A question the assistant answers by itself, and the second recogniser rewriting its words while
/// it waits or after it was answered: the turn keeps its id and its times and its text changes.
@Suite("Automatic answers and a line that is rewritten")
struct RefinementAutoAnswerTests {
    private let heard = "qual é o prazo do pulo recu este novo?"
    private let better = "Qual é o prazo do pull request novo?"
    private let settle = AutoAnswerTrigger.Options().settleDelay

    private func turn(_ text: String, id: String = "them-0", from start: TimeInterval = 6, to end: TimeInterval = 9) -> SpeakerTurn {
        SpeakerTurn(speaker: .them, start: start, end: end, text: text, segmentIDs: [id], isPending: false, id: id)
    }

    /// A trigger that has taken its first look at an empty meeting.
    private func trigger() -> AutoAnswerTrigger {
        var trigger = AutoAnswerTrigger()
        _ = trigger.evaluate(AutoAnswerObservation(now: 0, turns: []))
        return trigger
    }

    private func look(
        _ trigger: inout AutoAnswerTrigger, at now: TimeInterval, _ turns: [SpeakerTurn],
        requests: [AutoAnswerRequest] = [], conditions: AutoAnswerConditions = AutoAnswerConditions()
    ) -> AutoAnswerDecision {
        trigger.evaluate(AutoAnswerObservation(now: now, turns: turns, requests: requests, conditions: conditions))
    }

    private func fires(_ decision: AutoAnswerDecision) -> Bool {
        if case .fire = decision { true } else { false }
    }

    @Test func aQuestionThatWasAnsweredIsNotAnsweredAgainWhenItsWordsAreRewritten() {
        var trigger = trigger()
        let due = 9.4 + settle
        _ = look(&trigger, at: 9.4, [turn(heard)])
        let first = look(&trigger, at: due, [turn(heard)])
        #expect(fires(first))

        // The assistant was asked, so the meeting has a request at that moment, as the session records it.
        let requests = [AutoAnswerRequest(at: due, isAutomatic: true)]
        // A second and a half later the second recogniser's words replace the turn's text.
        var decisions: [AutoAnswerDecision] = []
        var time = due + 1.5
        while time < due + 30 {
            decisions.append(look(&trigger, at: time, [turn(better)], requests: requests))
            time += 0.1
        }
        #expect(!decisions.contains(where: fires))
    }

    @Test func aQuestionRewrittenWhileItWaitsIsAnsweredOnceAndWithTheNewWords() throws {
        var trigger = trigger()
        _ = look(&trigger, at: 9.4, [turn(heard)])
        // The rewrite lands before the settle delay is over (it is over at 10.4).
        var fired: [AutoAnswerQuestion] = []
        var time = 9.5
        while time < 25 {
            let words = time >= 10.0 ? better : heard
            if case .fire(let question) = look(&trigger, at: time, [turn(words)]) { fired.append(question) }
            time += 0.1
        }
        #expect(fired.count == 1)
        #expect(fired.first?.text == better)
    }

    @Test func aRewriteRestartsTheQuietWaitSoTheAnswerIsLaterByAtMostTheSettleDelay() throws {
        var withRewrite = trigger()
        var without = trigger()
        func firstFire(_ trigger: inout AutoAnswerTrigger, rewriteAt: TimeInterval?) -> TimeInterval? {
            var time = 9.4
            while time < 30 {
                let words = rewriteAt.map { time >= $0 } == true ? better : heard
                if fires(look(&trigger, at: time, [turn(words)])) { return time }
                time += 0.1
            }
            return nil
        }
        let plain = try #require(firstFire(&without, rewriteAt: nil))
        let rewritten = try #require(firstFire(&withRewrite, rewriteAt: 10.0))
        #expect(rewritten >= plain)
        #expect(rewritten - plain <= settle + 0.15)
    }

    @Test func aQuestionHeldBackForAnotherReasonIsNotAnsweredLateWhenItsWordsAreRewritten() {
        // A question that was held back (the person was typing, the meeting was paused, an answer was
        // being written, there was no assistant) was decided at its moment. The rewrite keeps the
        // turn and its times, so it is the same question: answering it a few seconds later, when the
        // other side has moved on, is what the trigger is meant not to do.
        let reasons: [(AutoAnswerSkip, (inout AutoAnswerConditions) -> Void)] = [
            (.typing, { $0.isTyping = true }),
            (.paused, { $0.isPaused = true }),
            (.answering, { $0.isAnswering = true }),
            (.assistantUnavailable, { $0.assistantIsAvailable = false })
        ]
        for (reason, hold) in reasons {
            var trigger = trigger()
            var held = AutoAnswerConditions()
            hold(&held)
            _ = look(&trigger, at: 9.4, [turn(heard)], conditions: held)
            let decision = look(&trigger, at: 9.4 + settle, [turn(heard)], conditions: held)
            guard case .skip(reason, _) = decision else {
                Issue.record("expected the question to be held back for \(reason), got \(decision)")
                continue
            }
            // Same words: decided already, nothing more happens.
            #expect(look(&trigger, at: 15, [turn(heard)]) == .idle(.alreadyDecided))

            // Rewritten, with whatever held it back gone: still the same question, still decided.
            var decisions: [AutoAnswerDecision] = []
            var time = 16.0
            while time < 30 {
                decisions.append(look(&trigger, at: time, [turn(better)]))
                time += 0.1
            }
            #expect(decisions.allSatisfy { $0 == .idle(.alreadyDecided) }, "\(reason)")
        }
    }

    @Test func aQuestionHeldBackByTheCooldownIsNotAnsweredLateWhenItsWordsAreRewritten() {
        var trigger = trigger()
        // An earlier question was answered by the trigger just before.
        let earlier = turn("qual é o orçamento total do projeto novo?", id: "them-earlier", from: 1, to: 3)
        _ = look(&trigger, at: 3.4, [earlier])
        #expect(fires(look(&trigger, at: 3.4 + settle, [earlier])))

        let both = [earlier, turn(heard)]
        _ = look(&trigger, at: 9.4, both)
        let held = look(&trigger, at: 9.4 + settle, both)
        guard case .skip(.cooldown, _) = held else {
            Issue.record("expected the question to be held back by the cooldown, got \(held)")
            return
        }
        // Long after the cooldown, a rewrite of it is not a question to answer.
        #expect(look(&trigger, at: 40, [earlier, turn(better)]) == .idle(.alreadyDecided))
    }

    @Test func aQuestionThatWasThereWhenTheFeatureWasSwitchedOnIsLeftAloneWhenItsWordsAreRewritten() {
        var trigger = AutoAnswerTrigger()
        // The first look at all finds the question already there.
        #expect(look(&trigger, at: 20, [turn(heard)]) == .idle(.alreadyDecided))
        var decisions: [AutoAnswerDecision] = []
        var time = 21.0
        while time < 40 {
            decisions.append(look(&trigger, at: time, [turn(better)]))
            time += 0.1
        }
        #expect(decisions.allSatisfy { $0 == .idle(.alreadyDecided) })
    }

    @Test func aQuestionThatWasThereWhenTheFeatureWasSwitchedOnIsLeftAloneWhenItsTurnGrowsWithAPleasantry() {
        var trigger = AutoAnswerTrigger()
        #expect(look(&trigger, at: 20, [turn(heard)]) == .idle(.alreadyDecided))
        // "Entendeu?" is not worth an answer, and the question before it is the one it was.
        let grown = turn(heard + " Entendeu?", to: 11)
        var decisions: [AutoAnswerDecision] = []
        var time = 21.0
        while time < 40 {
            decisions.append(look(&trigger, at: time, [grown]))
            time += 0.1
        }
        #expect(decisions.allSatisfy { $0 == .idle(.alreadyDecided) })
    }

    @Test func aTurnThatGrowsWithANewQuestionIsANewQuestion() throws {
        var trigger = trigger()
        var typing = AutoAnswerConditions()
        typing.isTyping = true
        _ = look(&trigger, at: 9.4, [turn(heard)], conditions: typing)
        guard case .skip(.typing, _) = look(&trigger, at: 9.4 + settle, [turn(heard)], conditions: typing) else {
            Issue.record("expected the first question to be held back while typing")
            return
        }
        // The other side goes on in the same turn with something else to ask, which ends it later.
        let second = "E qual é o orçamento para esse trabalho?"
        let grown = turn(heard + " " + second, to: 12)
        var fired: [AutoAnswerQuestion] = []
        var time = 12.4
        while time < 30 {
            if case .fire(let question) = look(&trigger, at: time, [grown]) { fired.append(question) }
            time += 0.1
        }
        #expect(fired.map(\.text) == [second])
    }

    @Test func aTurnReadAgainWithAnEndInTheSameTenthOfASecondIsTheSameQuestion() {
        var trigger = trigger()
        var typing = AutoAnswerConditions()
        typing.isTyping = true
        _ = look(&trigger, at: 9.4, [turn(heard, to: 9.0)], conditions: typing)
        _ = look(&trigger, at: 9.4 + settle, [turn(heard, to: 9.0)], conditions: typing)
        #expect(look(&trigger, at: 20, [turn(better, to: 9.04)]) == .idle(.alreadyDecided))
    }

    @Test func aRewriteThatOnlyChangesCaseAndPunctuationIsTheSameQuestion() {
        var trigger = trigger()
        let due = 9.4 + settle
        _ = look(&trigger, at: 9.4, [turn("qual é o prazo da entrega?")])
        #expect(fires(look(&trigger, at: due, [turn("qual é o prazo da entrega?")])))
        // "Qual é o prazo da entrega?" normalises to the same words: already decided.
        #expect(look(&trigger, at: due + 2, [turn("Qual é o prazo da entrega?")]) == .idle(.alreadyDecided))
    }
}
