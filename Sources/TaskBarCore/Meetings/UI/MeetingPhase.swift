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
    /// The recording has ended and the meeting is saved. The panel shows its Done card until it is
    /// dismissed, and a new recording may start meanwhile. The summary is not a phase: it is a job
    /// on the saved meeting, which goes on whatever the next recording does.
    case done

    public enum Event: Equatable, Sendable {
        case startRequested
        /// Capture is running.
        case prepared
        case preparationFailed
        case pauseToggled
        /// What to do with the recording is `verdict`'s to say: one that came to nothing is
        /// discarded, anything else is saved, and summarised when `summarize` is on and it is worth one.
        case stopRequested(RecordingVerdict, summarize: Bool)
        /// The user closed the Done card.
        case dismissed
    }

    public enum Effect: Equatable, Sendable {
        /// Set up capture and start recording.
        case beginPreparation
        case pauseRecorder
        case resumeRecorder
        /// Stop the recorder and save the meeting. With `summarize`, the summary then starts as a
        /// background job on the saved meeting.
        case finish(summarize: Bool)
        /// Stop the recorder and delete the meeting: it holds nothing worth keeping.
        case discard
        /// Tell the user capture could not start.
        case reportPreparationFailure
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
            guard case .keep = verdict else { return Transition(phase: .idle, effects: [.discard]) }
            return Transition(phase: .done, effects: [.finish(summarize: summarize && verdict.isWorthSummarizing)])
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

    /// A new recording may start. Not while one runs or is being set up; a summary still being
    /// written for the last one is no reason to wait.
    public var canStart: Bool { self == .idle || self == .done }

    /// Hiding the panel closes the Done card, and opening the panel over one nobody is looking at
    /// closes it first. The card is a message about a meeting that is saved, not a place: left
    /// standing, the panel's shortcut would show yesterday's card for ever and never the Ready card,
    /// and "Start recording when the panel opens" would never apply again.
    public var isClosedByHidingThePanel: Bool { self == .done }

    /// The menu bar symbol. Monochrome and without red, as the spec asks.
    public var statusSymbol: String {
        switch self {
        case .recording: "waveform"
        case .paused: "waveform.slash"
        default: "checklist"
        }
    }
}
