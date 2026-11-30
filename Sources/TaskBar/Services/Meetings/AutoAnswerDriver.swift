import Foundation
import TaskBarCore

/// Runs `AutoAnswerTrigger` against a live meeting: looks at the conversation when it changes,
/// sleeps until the one moment a pending question can become due, and asks for the answer.
///
/// It listens to the recorder's snapshots like the panel does, but only while "Answer questions
/// automatically" is on for the meeting, so a meeting without it costs nothing more than before.
/// Snapshots come whenever something changed, and nothing is scheduled while there is no question
/// waiting: a quiet call has no timer running.
@MainActor
final class AutoAnswerDriver {
    /// What the driver needs to know of the session, and what it asks of it.
    struct Hooks {
        /// The state of the meeting besides the conversation. `isEnabled` and `isPaused` are the
        /// driver's own.
        var conditions: @MainActor () -> AutoAnswerConditions
        var requests: @MainActor () -> [AutoAnswerRequest]
        var fire: @MainActor (AutoAnswerQuestion) -> Void
        var record: @MainActor (AutoAnswerEvent) -> Void
    }

    private let recorder: any MeetingRecording
    private let hooks: Hooks
    private var trigger: AutoAnswerTrigger
    private var snapshotTask: Task<Void, Never>?
    private var wakeTask: Task<Void, Never>?
    private var isPaused = false

    init(recorder: any MeetingRecording, options: AutoAnswerTrigger.Options = .init(), hooks: Hooks) {
        self.recorder = recorder
        self.hooks = hooks
        trigger = AutoAnswerTrigger(options: options)
    }

    var isRunning: Bool { snapshotTask != nil }

    func start() {
        guard snapshotTask == nil else { return }
        // What was said before it was switched on is left alone: the first look takes the baseline.
        trigger.reset()
        let recorder = recorder
        snapshotTask = Task { [weak self] in
            for await snapshot in await recorder.snapshots() {
                guard !Task.isCancelled else { break }
                self?.look(turns: snapshot.turns, volatile: snapshot.volatile, isPaused: snapshot.isPaused)
            }
        }
    }

    func stop() {
        snapshotTask?.cancel()
        snapshotTask = nil
        wakeTask?.cancel()
        wakeTask = nil
    }

    // MARK: Looking

    private func look(turns: [SpeakerTurn], volatile: [MeetingSpeaker: String], isPaused: Bool) {
        self.isPaused = isPaused
        var conditions = hooks.conditions()
        conditions.isEnabled = true
        conditions.isPaused = isPaused
        let now = recorder.elapsedNow()
        let decision = trigger.evaluate(AutoAnswerObservation(
            now: now, turns: turns, volatile: volatile, requests: hooks.requests(), conditions: conditions
        ))
        switch decision {
        case .idle:
            cancelWake()
        case .wait(let until):
            scheduleWake(after: until - now)
        case .fire(let question):
            cancelWake()
            hooks.record(AutoAnswerEvent(at: now, question: question, outcome: .fired))
            hooks.fire(question)
        case .skip(let reason, let question):
            cancelWake()
            hooks.record(AutoAnswerEvent(at: now, question: question, outcome: .skipped(reason)))
        }
    }

    /// One timer, for the one moment the decision can change by time passing alone. It looks at
    /// the recorder afresh when it goes off, because a change since the last snapshot may not have
    /// been delivered yet.
    private func scheduleWake(after delay: TimeInterval) {
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(delay, 0.05)))
            guard !Task.isCancelled, let self else { return }
            let state = await self.recorder.transcriptState()
            guard !Task.isCancelled else { return }
            self.look(turns: TranscriptAssembler.turns(from: state.filtered), volatile: state.partials, isPaused: self.isPaused)
        }
    }

    private func cancelWake() {
        wakeTask?.cancel()
        wakeTask = nil
    }
}
