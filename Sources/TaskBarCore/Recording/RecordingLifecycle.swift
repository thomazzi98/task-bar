import Foundation

/// The phases of one screen recording and what each request does in each of them.
///
/// The recorder is called from the main actor, from ScreenCaptureKit's threads and from its own
/// tasks, and the dangerous moments are the ones where two of those meet: a stop that arrives while
/// the start is still waiting for a permission prompt, a window that closes while the person clicks
/// stop. Deciding them in one place, as plain values, is what makes them checkable. The recorder
/// holds one of these behind its lock and does what each call says.
///
/// A recording goes idle, starting, recording, finishing, finished. A start that fails goes back to
/// idle; one that was stopped goes to finished, and so does a stop that finds nothing running.
public struct RecordingLifecycle: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        /// `start()` is running: permission, the list of what can be captured, the file, the stream.
        case starting
        case recording
        /// The file is being made.
        case finishing
        /// Over, for good: this recorder does not record again.
        case finished
    }

    /// What `requestStop()` tells the recorder to do.
    public enum StopAction: Equatable, Sendable {
        /// Nothing is running: the recorder is finished and there is nothing to make.
        case nothingToFinish
        /// A start is in flight. It stops at its next step, tears down what it made and fails with
        /// `ScreenRecordingFailure.cancelled`; the stop waits for that, but not for ever.
        case cancelStart
        /// The recording is running: stop it and make the file.
        case finishRecording
        /// Someone already asked: share their result.
        case joinFinishing
    }

    /// What `startSucceeded()` tells the recorder.
    public enum StartOutcome: Equatable, Sendable {
        case recording
        /// The recording ended by itself while the start was still finishing: it started, and it
        /// is over. The owner is told through the ended handler, as for any other end.
        case recordingThenEnd(ScreenRecordingEndReason)
        /// A stop was asked, or the start was abandoned: tear everything down.
        case cancelled
    }

    /// What `requestPause()` tells the recorder to do.
    public enum PauseAction: Equatable, Sendable {
        /// The recording is running: pause it now.
        case pause
        /// A start is in flight. The request is remembered and the recording begins paused.
        case afterStart
        /// Already paused, or there is nothing to pause: the recorder is idle, finishing or finished.
        case unchanged
    }

    /// What `requestResume()` tells the recorder to do.
    public enum ResumeAction: Equatable, Sendable {
        /// The recording is paused: go on.
        case resume
        /// Not paused, or there is nothing to resume. This includes a pause that was only waiting for
        /// the start to finish, which is cancelled.
        case unchanged
    }

    public private(set) var phase = Phase.idle
    /// Which start the callbacks belong to. A failed start leaves the recorder idle and it may start
    /// again, and a late callback of the first attempt must not end the second.
    public private(set) var generation = 0
    /// A stop was asked while starting.
    public private(set) var isStopRequested = false
    private var endedDuringStart: ScreenRecordingEndReason?
    private var isResultClaimed = false
    private var isPausedWhileRecording = false
    private var isPauseAskedWhileStarting = false

    public init() {}

    /// The recording is running and paused. False once it is finishing: what a pause means to a
    /// recording that is ending is the recorder's to say in its result.
    public var isPaused: Bool { phase == .recording && isPausedWhileRecording }

    /// A pause was asked for while the recording was starting, and will take effect as soon as it
    /// has started. What a person who pressed pause wants to see is "paused", so the interface treats
    /// it as one: `isPaused || isPausePending`.
    public var isPausePending: Bool { phase == .starting && isPauseAskedWhileStarting && !isStopRequested }

    // MARK: Starting

    /// Moves from idle to starting and returns the number of this attempt, or nil when the
    /// recorder is not idle: a recorder records once.
    public mutating func begin() -> Int? {
        guard phase == .idle else { return nil }
        phase = .starting
        generation += 1
        isStopRequested = false
        endedDuringStart = nil
        isPausedWhileRecording = false
        isPauseAskedWhileStarting = false
        return generation
    }

    /// Whether the start may go on. Asked after every step that waits.
    public var shouldContinueStart: Bool { phase == .starting && !isStopRequested }

    /// The last step of a start. Only here does the recording become one, and only if nobody asked
    /// to stop in the meantime: a start never succeeds after a stop was requested.
    public mutating func startSucceeded() -> StartOutcome {
        guard shouldContinueStart else { return .cancelled }
        let wasPauseAsked = isPauseAskedWhileStarting
        isPauseAskedWhileStarting = false
        if let reason = endedDuringStart {
            phase = .finishing
            return .recordingThenEnd(reason)
        }
        phase = .recording
        // A pause asked for during the start is a pause from the first moment: `isPaused` is true as
        // this returns, and the recorder tells its pipeline.
        isPausedWhileRecording = wasPauseAsked
        return .recording
    }

    /// The start is over without a recording, because it failed or because it was told to give
    /// up. A recorder that failed may start again; one that was stopped is finished.
    public mutating func startDidNotSucceed() {
        guard phase == .starting else { return }
        phase = isStopRequested ? .finished : .idle
        endedDuringStart = nil
        isPauseAskedWhileStarting = false
    }

    /// The stop that is waiting for a start to give up has waited long enough. The recorder is
    /// finished from here, so the start finds out the next time it looks, whatever it is waiting
    /// on. Returns whether anything changed.
    @discardableResult
    public mutating func abandonStart() -> Bool {
        guard phase == .starting, isStopRequested else { return false }
        phase = .finished
        return true
    }

    // MARK: Ending

    public mutating func requestStop() -> StopAction {
        switch phase {
        case .idle:
            phase = .finished
            return .nothingToFinish
        case .starting:
            guard !isStopRequested else { return .joinFinishing }
            isStopRequested = true
            return .cancelStart
        case .recording:
            phase = .finishing
            return .finishRecording
        case .finishing, .finished:
            return .joinFinishing
        }
    }

    /// The capture ended by itself (`attempt` is the `generation` it was started in). True when the
    /// recorder should finish now. During a start the end is remembered and acted on once the
    /// start succeeds; if it never does, it is forgotten. A stop that was asked first owns the end.
    public mutating func requestEnd(_ reason: ScreenRecordingEndReason, attempt: Int) -> Bool {
        guard attempt == generation else { return false }
        switch phase {
        case .starting:
            if !isStopRequested, endedDuringStart == nil { endedDuringStart = reason }
            return false
        case .recording:
            phase = .finishing
            return true
        case .idle, .finishing, .finished:
            return false
        }
    }

    public mutating func finishCompleted() {
        if phase == .finishing { phase = .finished }
    }

    // MARK: Pausing

    /// Asked for by the person. Safe in any phase and when repeated: it never fails, and what it
    /// cannot do it says is unchanged. A pause during the start is not lost, because a person who
    /// pressed pause does not want the next seconds recorded; it is remembered and applied when the
    /// recording has begun.
    public mutating func requestPause() -> PauseAction {
        switch phase {
        case .starting:
            guard !isStopRequested, !isPauseAskedWhileStarting else { return .unchanged }
            isPauseAskedWhileStarting = true
            return .afterStart
        case .recording:
            guard !isPausedWhileRecording else { return .unchanged }
            isPausedWhileRecording = true
            return .pause
        case .idle, .finishing, .finished:
            return .unchanged
        }
    }

    /// The opposite, with the same rules. A resume after the recording ended by itself, or after a
    /// stop, finds nothing to resume.
    public mutating func requestResume() -> ResumeAction {
        switch phase {
        case .starting:
            isPauseAskedWhileStarting = false
            return .unchanged
        case .recording:
            guard isPausedWhileRecording else { return .unchanged }
            isPausedWhileRecording = false
            return .resume
        case .idle, .finishing, .finished:
            return .unchanged
        }
    }

    // MARK: The result

    /// Whoever takes the result first has it. A recording that ended by itself gives its result
    /// to the owner's handler, unless `stop()` was called before the handler got it, in which case
    /// `stop()` returns it and the handler is not called. The recorder takes it at the start of every
    /// `stop()`, and for the handler when the result is ready. A `stop()` after the handler was
    /// called still returns the same value, which is what makes it safe to call twice.
    public mutating func claimResult() -> Bool {
        guard !isResultClaimed else { return false }
        isResultClaimed = true
        return true
    }
}
