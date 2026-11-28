import Foundation

/// Where the live meeting is in its life, as the interface sees it.
///
/// A pure reducer in the style of `PopoverBehavior`: the view model feeds it real events and
/// carries out the effects it returns, so the rules (what a Stop does, when the action keys are
/// registered, which icon the menu bar shows) can be tested without a window or a recorder.
public enum MeetingPhase: Equatable, Sendable {
    /// Nothing is recording. The Meetings tab shows its start card.
    case idle
    /// Start was requested and capture is being set up (permissions, speech model, the folder).
    case preparing
    case recording
    case paused
    /// The recording has ended and the meeting is being finished: transcript saved, summary written.
    case summarizing
    /// The meeting is saved. The panel shows its Done card until it is dismissed.
    case done

    public enum Event: Equatable, Sendable {
        case startRequested
        /// Capture is running.
        case prepared
        case preparationFailed
        case pauseToggled
        /// What to do with the recording is `verdict`'s to say: a short one that came to nothing is
        /// discarded, anything else is saved, and summarised only when it has a transcript.
        case stopRequested(RecordingVerdict, summarize: Bool)
        case summaryFinished
        case summaryFailed
        /// The user closed the Done card.
        case dismissed
    }

    public enum Effect: Equatable, Sendable {
        /// Set up capture and start recording.
        case beginPreparation
        case pauseRecorder
        case resumeRecorder
        /// Stop the recorder, save the meeting and, when asked, write the summary.
        case finish(summarize: Bool)
        /// Stop the recorder and delete the meeting: it holds nothing worth keeping.
        case discard
        /// Tell the user capture could not start.
        case reportPreparationFailure
        /// Tell the user the meeting was saved without a summary.
        case reportSummaryFailure
    }

    public struct Transition: Equatable, Sendable {
        public var phase: MeetingPhase
        public var effects: [Effect]

        public init(phase: MeetingPhase, effects: [Effect] = []) {
            self.phase = phase
            self.effects = effects
        }
    }

    /// The phase after `event`, and what to do about it. An event that makes no sense in this
    /// phase (a second Start, a Stop while idle) changes nothing and asks for nothing, which is
    /// what lets a hotkey or a double click fire twice harmlessly.
    public func reduced(by event: Event) -> Transition {
        switch (self, event) {
        case (.idle, .startRequested), (.done, .startRequested):
            return Transition(phase: .preparing, effects: [.beginPreparation])
        case (.preparing, .prepared):
            return Transition(phase: .recording)
        case (.preparing, .preparationFailed):
            return Transition(phase: .idle, effects: [.reportPreparationFailure])
        case (.recording, .pauseToggled):
            return Transition(phase: .paused, effects: [.pauseRecorder])
        case (.paused, .pauseToggled):
            return Transition(phase: .recording, effects: [.resumeRecorder])
        case (.recording, .stopRequested(let verdict, let summarize)),
             (.paused, .stopRequested(let verdict, let summarize)):
            guard case .keep(let hasTranscript) = verdict else { return Transition(phase: .idle, effects: [.discard]) }
            return summarize && hasTranscript
                ? Transition(phase: .summarizing, effects: [.finish(summarize: true)])
                : Transition(phase: .done, effects: [.finish(summarize: false)])
        case (.summarizing, .summaryFinished):
            return Transition(phase: .done)
        case (.summarizing, .summaryFailed):
            return Transition(phase: .done, effects: [.reportSummaryFailure])
        case (.done, .dismissed):
            return Transition(phase: .idle)
        default:
            return Transition(phase: self)
        }
    }

    /// Applies `event` and returns the effects to carry out.
    public mutating func handle(_ event: Event) -> [Effect] {
        let transition = reduced(by: event)
        self = transition.phase
        return transition.effects
    }

    /// The Meeting-only hotkeys (Answer, Say next, Screen, Catch up, Question and the rest) are captured
    /// system-wide only while there is a meeting to act on, and released at Stop.
    public var registersActionHotKeys: Bool { isLive }

    /// Capture is running, possibly paused.
    public var isLive: Bool { self == .recording || self == .paused }

    /// A new recording may start. Not while one runs, is being set up or is being summarised.
    public var canStart: Bool { self == .idle || self == .done }

    /// The menu bar symbol. Monochrome and without red, as the spec asks.
    public var statusSymbol: String {
        switch self {
        case .recording: "waveform"
        case .paused: "waveform.slash"
        default: "checklist"
        }
    }
}
