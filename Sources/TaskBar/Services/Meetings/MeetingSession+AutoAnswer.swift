import Foundation
import TaskBarCore

/// Answering the other side's questions without being asked.
///
/// The decisions are `AutoAnswerTrigger`'s (pure, in the core); this is where they meet the
/// session: what the trigger is told about the meeting, and the one request it makes, which is the
/// same `Answer` a key press makes, marked as automatic.
extension MeetingSession {
    /// Switches the meeting's automatic answers on or off. Off, nothing listens and nothing is
    /// scheduled. A meeting that has ended or has no assistant stays off.
    func setAnswersAutomatically(_ on: Bool) {
        let shouldRun = on && !hasEnded && hasAssistant
        answersAutomatically = shouldRun
        guard shouldRun else {
            autoAnswerDriver?.stop()
            return
        }
        if autoAnswerDriver == nil {
            autoAnswerDriver = AutoAnswerDriver(
                recorder: recorder,
                hooks: AutoAnswerDriver.Hooks(
                    conditions: { [weak self] in self?.autoAnswerConditions() ?? AutoAnswerConditions(assistantIsAvailable: false) },
                    requests: { [weak self] in
                        self?.cards.map { AutoAnswerRequest(at: $0.askedAt, isAutomatic: $0.isAutomatic) } ?? []
                    },
                    fire: { [weak self] question in self?.answerAutomatically(question) },
                    record: { [weak self] event in self?.autoAnswerEvents.append(event) }
                )
            )
        }
        autoAnswerDriver?.start()
    }

    /// The meeting is over or being left: nothing may be asked of the assistant from now on.
    func stopAnsweringAutomatically() {
        autoAnswerDriver?.stop()
        answersAutomatically = false
    }

    private func autoAnswerConditions() -> AutoAnswerConditions {
        AutoAnswerConditions(
            isAnswering: isAnswering || isPreparingRequest,
            isTyping: userIsTyping,
            assistantIsAvailable: hasAssistant && agentStatus.unavailableMessage == nil
        )
    }

    private func answerAutomatically(_ question: AutoAnswerQuestion) {
        guard answersAutomatically, !hasEnded else { return }
        Log.meeting.info("answering a question automatically")
        let id = ask(.answerLastQuestion, automatic: true)
        onAutomaticAnswer?(id)
    }
}
