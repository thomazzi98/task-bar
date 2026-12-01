import Foundation

/// What to do about requests to the server that fail. Pure, so the rule that decides when Whisper is
/// given up on is tested without a server.
///
/// A server that keeps failing is started again, and a meeting in which that does not help goes on
/// without Whisper: a second pass that does not work must not cost the meeting anything. Giving up
/// belongs to the meeting, though. A dictation is one request and a fresh attempt, so it is never
/// refused because an earlier meeting struggled, and a meeting that gave up does not carry that
/// into the next thing the person does.
public struct WhisperFailurePolicy: Sendable, Equatable {
    /// After this many requests in a row that failed, the server is started again.
    public static let failuresBeforeRestart = 3
    /// After this many restarts in one meeting, Whisper is given up for it.
    public static let restartsBeforeGivingUp = 3

    public enum Action: Sendable, Equatable {
        case none
        /// Stop the server: the next request starts a new one.
        case restartServer
        /// Stop the server, and send the rest of this meeting no more requests.
        case giveUpOnMeeting
    }

    private var consecutiveFailures = 0
    private var restartsInMeeting = 0
    private var hasGivenUpOnMeeting = false

    public init() {}

    /// Whether a request may be sent. A meeting's may not once the meeting has been given up on;
    /// a dictation's always may.
    public func allows(forMeeting: Bool) -> Bool {
        !(forMeeting && hasGivenUpOnMeeting)
    }

    public var hasGivenUp: Bool { hasGivenUpOnMeeting }

    /// A meeting begins, or ends: what was counted for the one before is forgotten.
    public mutating func resetForMeeting() {
        consecutiveFailures = 0
        restartsInMeeting = 0
        hasGivenUpOnMeeting = false
    }

    public mutating func succeeded() {
        consecutiveFailures = 0
    }

    /// A request failed. `duringMeeting` says which kind it was: only a meeting's failures count
    /// towards giving up.
    public mutating func failed(duringMeeting: Bool) -> Action {
        consecutiveFailures += 1
        guard consecutiveFailures >= Self.failuresBeforeRestart else { return .none }
        consecutiveFailures = 0
        guard duringMeeting else { return .restartServer }
        restartsInMeeting += 1
        if restartsInMeeting > Self.restartsBeforeGivingUp {
            hasGivenUpOnMeeting = true
            return .giveUpOnMeeting
        }
        return .restartServer
    }
}
