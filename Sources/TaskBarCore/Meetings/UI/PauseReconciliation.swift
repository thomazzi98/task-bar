import Foundation

/// The step that brings a recorder to where the last request wants it.
///
/// A pause or a resume takes seconds, and the person (or the Mac waking up) can ask for the
/// opposite meanwhile. The recorder keeps what was last asked for and runs one step at a time until
/// nothing is left to do, so the latest request always wins and none is dropped.
public enum PauseStep: Equatable, Sendable {
    case pause
    case resume

    /// The next step, or nil when the recorder is already where `wantsPaused` says. A recorder
    /// that is neither recording nor paused (not started, stopping, stopped) has nothing to do.
    public static func next(wantsPaused: Bool, isRecording: Bool, isPaused: Bool) -> PauseStep? {
        if wantsPaused, isRecording { return .pause }
        if !wantsPaused, isPaused { return .resume }
        return nil
    }
}

extension MeetingPhase {
    /// The phase to show once the recorder reports whether it is paused, or nil when what is shown
    /// is right already or cannot be judged.
    ///
    /// The interface flips to paused or recording as soon as the person asks, before the recorder
    /// has done it. So while any request is still in flight a difference is expected and left
    /// alone; once none is, the recorder is the truth about whether it records, and the interface
    /// follows it, so the two can never stay inverted.
    public func following(recorderIsPaused: Bool, requestsInFlight: Int) -> MeetingPhase? {
        guard requestsInFlight == 0, isLive else { return nil }
        let wanted: MeetingPhase = recorderIsPaused ? .paused : .recording
        return wanted == self ? nil : wanted
    }
}
