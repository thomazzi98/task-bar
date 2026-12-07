import Foundation

/// Where a screen recording is in its life, as the interface sees it.
///
/// A pure reducer in the style of `MeetingPhase`: the view model feeds it real events and carries
/// out the effects it returns, so what the shortcut, the menu and the stop icon do in each phase
/// can be tested without a window or a recorder. One `toggleRequested` serves all three.
public enum ScreenRecordingPhase: Equatable, Sendable {
    /// Nothing is recording.
    case idle
    /// The picker is on screen and the person is choosing what to record.
    case choosing
    /// Something was chosen and a number counts down on that display (Settings > Screen recording >
    /// Count down before recording). Nothing is captured yet, so there is no file to keep and no
    /// stop icon: the shortcut, the menu, the card and Esc give it up.
    case countingDown
    /// Something was chosen and the recorder is starting: macOS may be asking for a permission.
    case starting
    case recording
    /// The recording is paused: capture goes on but nothing is written, and the time paused is not
    /// in the file. Stop still works from here, and so does everything that ends a recording.
    case paused
    /// Stop was pressed, or the recording ended, and the file is being finished. Finishing an hour
    /// of video is disk speed, so this is a state the interface shows and not a moment.
    case finishing

    public enum Event: Equatable, Sendable {
        /// The shortcut, "Record Screen…" or "Stop Screen Recording" in the menu, or a click on the
        /// stop icon: whichever of start and stop makes sense now.
        case toggleRequested
        /// A Stop button.
        case stopRequested
        case pickerChose
        /// The same, with a countdown to wait out before the recorder starts.
        case pickerChoseWithCountdown
        case countdownFinished
        case pickerCancelled
        /// Pause or resume, from the menu, the card or the shortcut.
        case pauseRequested
        case resumeRequested
        case startSucceeded
        /// The recorder started and had been asked to pause while it did: it begins paused.
        case startSucceededPaused
        case startFailed
        /// The recorder began finishing the file because the recording ended without being asked to (the
        /// window closed, the disk filled up). What was still being offered, pause or resume, is not
        /// any more.
        case endingByItself
        /// The recording ended without being asked to (the window closed, the disk filled up), and the
        /// file is final.
        case endedByItself
        /// The file is final.
        case finished
    }

    public enum Effect: Equatable, Sendable {
        case showPicker
        case closePicker
        case beginStopping
        case cancelCountdown
        case pauseRecorder
        case resumeRecorder
    }

    public struct Transition: Equatable, Sendable {
        public var phase: ScreenRecordingPhase
        public var effects: [Effect]

        public init(phase: ScreenRecordingPhase, effects: [Effect] = []) {
            self.phase = phase
            self.effects = effects
        }
    }

    /// The phase after `event`, and what to do about it. An event that makes no sense in this phase
    /// (a second press while the file is finished, a Stop with nothing recording) changes nothing
    /// and asks for nothing, which is what lets a shortcut and a click arrive twice harmlessly.
    public func reduced(by event: Event) -> Transition {
        switch (self, event) {
        case (.idle, .toggleRequested):
            return Transition(phase: .choosing, effects: [.showPicker])
        // The shortcut again while the picker is open closes it.
        case (.choosing, .toggleRequested):
            return Transition(phase: .idle, effects: [.closePicker])
        case (.choosing, .pickerChose):
            return Transition(phase: .starting)
        case (.choosing, .pickerChoseWithCountdown):
            return Transition(phase: .countingDown)
        case (.choosing, .pickerCancelled):
            return Transition(phase: .idle)
        case (.countingDown, .countdownFinished):
            return Transition(phase: .starting)
        // The shortcut, the menu, the card and Esc all give a countdown up: nothing was captured.
        case (.countingDown, .toggleRequested), (.countingDown, .stopRequested):
            return Transition(phase: .idle, effects: [.cancelCountdown])
        case (.starting, .startSucceeded):
            return Transition(phase: .recording)
        case (.starting, .startSucceededPaused):
            return Transition(phase: .paused)
        // The shortcut, the menu and the card cancel a start, which the recorder supports: it gives
        // up, and reports that nothing was recorded. Asked twice, it is asked once (the view model
        // answers a second request with nothing), and the phase stays until the recorder has answered.
        case (.starting, .toggleRequested), (.starting, .stopRequested):
            return Transition(phase: .starting, effects: [.beginStopping])
        // Ended before the start call came back, or stopped while it was still starting: there is
        // nothing left to finish.
        case (.starting, .startFailed), (.starting, .endedByItself), (.starting, .finished):
            return Transition(phase: .idle)
        // Stop is the one thing a click on the icon, the shortcut and the Stop buttons do, paused or
        // not: pause and resume have controls of their own.
        case (.recording, .toggleRequested), (.recording, .stopRequested),
             (.paused, .toggleRequested), (.paused, .stopRequested):
            return Transition(phase: .finishing, effects: [.beginStopping])
        // A pause needs a recording to pause, and a resume a pause to end. One that arrives while the
        // file is being finished is not kept: pausing a recording that is ending would be pausing
        // nothing.
        case (.recording, .pauseRequested):
            return Transition(phase: .paused, effects: [.pauseRecorder])
        case (.paused, .resumeRequested):
            return Transition(phase: .recording, effects: [.resumeRecorder])
        // While the recorder starts, a pause is kept: it is carried to the recorder, which begins
        // paused, and the phase becomes paused when the start succeeds (`startSucceededPaused`). A
        // resume that follows takes it back. The person who pressed the key does not want the first
        // seconds recorded, and the recorder keeps the request anyway.
        case (.starting, .pauseRequested):
            return Transition(phase: .starting, effects: [.pauseRecorder])
        case (.starting, .resumeRequested):
            return Transition(phase: .starting, effects: [.resumeRecorder])
        // The recorder has begun finishing a file it ended by itself: the pause controls go with it.
        case (.recording, .endingByItself), (.paused, .endingByItself):
            return Transition(phase: .finishing)
        // The recorder has finished the file by the time it says it ended.
        case (.recording, .endedByItself), (.recording, .finished), (.paused, .endedByItself), (.paused, .finished):
            return Transition(phase: .idle)
        case (.finishing, .finished), (.finishing, .endedByItself):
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

    /// The small icon in the menu bar exists: from the moment capture runs until the file is final,
    /// paused included.
    public var showsStopControl: Bool { self == .recording || self == .paused || self == .finishing }

    /// Capture is running, whether or not it is being written.
    public var isRunning: Bool { self == .recording || self == .paused }

    /// Nothing has started yet and the person can still change their mind: the picker is open, or a
    /// number is counting down.
    public var isWaitingToStart: Bool { self == .choosing || self == .countingDown }

    /// A pause can be asked for, and a resume.
    public var canPause: Bool { self == .recording }
    public var canResume: Bool { self == .paused }

    /// The pause shortcut is held system-wide: from the moment the recorder starts, so that a pause
    /// pressed as it begins is kept, until the recording ends. At any other time the key belongs to
    /// whatever app the person is typing in, as every combo does that nothing is using.
    public var registersPauseHotKey: Bool { self == .starting || isRunning }

    /// The menu bar must always carry one sign that the screen is being recorded. The stop icon is
    /// it, unless the menu bar has no room for it (a crowded bar, the notch): then TaskBar's own icon
    /// wears a mark for as long as the recording runs.
    public func needsMarkOnMainIcon(stopIconIsVisible: Bool) -> Bool {
        showsStopControl && !stopIconIsVisible
    }

    /// Another recording cannot start: one is being chosen, started, made or finished.
    public var isBusy: Bool { self != .idle }

    /// A recording is running or being finished, so quitting has a file to keep.
    public var holdsAFile: Bool { self == .starting || isRunning || self == .finishing }

    /// Whether the stop icon can be clicked. While the file is being finished it is shown disabled.
    public var stopControlIsEnabled: Bool { isRunning }

    /// The symbol of the stop icon. Never red and never a coloured dot: a recording of the screen
    /// is often shared, and a red mark draws eyes during a share. A paused recording has a shape of
    /// its own so that it can be told from one that is being written, and it does not blink.
    public var stopSymbol: String {
        switch self {
        case .finishing: "ellipsis.circle"
        case .paused: "pause.circle"
        default: "stop.circle"
        }
    }
}
