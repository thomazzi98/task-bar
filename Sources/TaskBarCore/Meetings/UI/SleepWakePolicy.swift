import Foundation

/// What a live meeting does when the Mac goes to sleep and wakes up.
///
/// A sleeping Mac captures nothing, and what the recorder would make of the gap is a stretch of
/// silence in the middle of a meeting. So the recording is paused at sleep, which puts a marker
/// in the transcript, and resumed shortly after wake, when the audio devices are back. Only a
/// pause made here is undone here: a meeting the person had paused stays paused, and one they
/// resumed or stopped themselves in the meantime is left alone.
///
/// A short sleep is a lid closed between two rooms. A long one is a call that ended without Stop
/// and a Mac left shut overnight: resuming it by itself would record the next morning silently, so
/// after more than `longSleep` the meeting stays paused and says why (see `Wake.stayPaused`).
///
/// The policy never reads the clock: the caller passes the moment of each event, so the rules can
/// be tested with made-up dates.
public struct SleepWakePolicy: Equatable, Sendable {
    /// How long after waking the recording resumes, for the audio devices to come back.
    public static let resumeDelay: TimeInterval = 2

    /// A sleep longer than this does not resume by itself.
    public static let longSleep: TimeInterval = 10 * 60

    /// What to do when the Mac wakes.
    public enum Wake: Equatable, Sendable {
        /// Nothing was paused here, so there is nothing to undo.
        case nothing
        /// The sleep was short: schedule the resume.
        case resume
        /// The Mac slept for `asleepFor` seconds: leave the meeting paused, and tell the person.
        case stayPaused(asleepFor: TimeInterval)
    }

    public private(set) var pausedForSleep = false
    /// When the pause for sleep began. Kept across a second sleep before the first wake resumed
    /// anything, so a night with a brief wake in the middle is still measured from the evening.
    private var sleptAt: Date?

    public init() {}

    /// The Mac is going to sleep at `now`. True when the meeting should be paused now.
    public mutating func willSleep(phase: MeetingPhase, at now: Date) -> Bool {
        guard phase == .recording else { return false }
        pausedForSleep = true
        sleptAt = now
        return true
    }

    /// The Mac woke up at `now`.
    public mutating func didWake(at now: Date) -> Wake {
        guard pausedForSleep else { return .nothing }
        let asleepFor = max(now.timeIntervalSince(sleptAt ?? now), 0)
        guard asleepFor > Self.longSleep else { return .resume }
        // The pause is the person's from here on: nothing is left to undo.
        pausedForSleep = false
        sleptAt = nil
        return .stayPaused(asleepFor: asleepFor)
    }

    /// The delay after waking has passed. True when the meeting should be resumed now, which is
    /// only when it is still paused: the person may have resumed or stopped it already.
    public mutating func resumeIsDue(phase: MeetingPhase) -> Bool {
        guard pausedForSleep else { return false }
        pausedForSleep = false
        sleptAt = nil
        return phase == .paused
    }

    /// How long the Mac slept, in the words of the notice: "12 min", "1 h 20 min", "8 h", "3 days".
    /// Rounded to the minute; from three hours the minutes are not worth saying, and from two days
    /// the hours are not.
    public static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int((max(seconds, 0) / 60).rounded())
        if minutes < 60 { return "\(max(minutes, 1)) min" }
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours >= 48 { return "\(Int((Double(minutes) / 1_440).rounded())) days" }
        return remainder == 0 || hours >= 3 ? "\(hours) h" : "\(hours) h \(remainder) min"
    }

    /// What the panel says while a meeting is left paused after a long sleep.
    public static func pausedNotice(asleepFor seconds: TimeInterval) -> String {
        "Paused while your Mac slept (\(durationText(seconds)))."
    }
}
