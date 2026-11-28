import Foundation

/// What a live meeting does when the Mac goes to sleep and wakes up.
///
/// A sleeping Mac captures nothing, and what the recorder would make of the gap is a stretch of
/// silence in the middle of a meeting. So the recording is paused at sleep, which puts a marker
/// in the transcript, and resumed shortly after wake, when the audio devices are back. Only a
/// pause made here is undone here: a meeting the person had paused stays paused, and one they
/// resumed or stopped themselves in the meantime is left alone.
public struct SleepWakePolicy: Equatable, Sendable {
    /// How long after waking the recording resumes, for the audio devices to come back.
    public static let resumeDelay: TimeInterval = 2

    public private(set) var pausedForSleep = false

    public init() {}

    /// The Mac is going to sleep. True when the meeting should be paused now.
    public mutating func willSleep(phase: MeetingPhase) -> Bool {
        guard phase == .recording else { return false }
        pausedForSleep = true
        return true
    }

    /// The Mac woke up. True when a resume should be scheduled.
    public func didWake() -> Bool {
        pausedForSleep
    }

    /// The delay after waking has passed. True when the meeting should be resumed now, which is
    /// only when it is still paused: the person may have resumed or stopped it already.
    public mutating func resumeIsDue(phase: MeetingPhase) -> Bool {
        guard pausedForSleep else { return false }
        pausedForSleep = false
        return phase == .paused
    }
}
