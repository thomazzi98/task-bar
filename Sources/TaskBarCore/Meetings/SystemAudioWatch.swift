import Foundation

/// What a stretch without callbacks from the Mac's audio capture means.
///
/// macOS drives a process tap only while something is playing. With the Mac silent the output
/// device stops and the tap's IO block is not called at all, whether or not capture is allowed.
/// Measured on macOS 26.7: no callback in sixty seconds with nothing playing, and callbacks at
/// once, on the same running tap, when another process started playing a silent file.
///
/// So "no callbacks" is the normal state of a quiet Mac: a recording started before the call, or
/// a pause in it. It is a fault only while another process is playing and still nothing arrives.
public struct SystemAudioWatch: Sendable {
    public enum Change: Equatable, Sendable {
        case none
        /// Another process is playing and nothing reaches the capture.
        case stalled
        /// Audio flows again, or nothing is playing any more, so there is nothing left to report.
        case recovered
    }

    /// Checks in a row, with something playing and nothing arriving, before it counts as stalled.
    /// One is not enough: the other process may have started a moment before the check.
    public static let checksBeforeStalled = 2

    public private(set) var isStalled = false
    private var silentChecks = 0

    public init() {}

    /// One periodic check.
    ///
    /// - Parameters:
    ///   - callbacksArrived: The capture was called back since the previous check.
    ///   - anotherProcessIsPlaying: Some other process is running audio output right now.
    public mutating func check(callbacksArrived: Bool, anotherProcessIsPlaying: Bool) -> Change {
        if callbacksArrived || !anotherProcessIsPlaying {
            // Flowing, or quiet. A quiet Mac proves nothing either way, so a stall reported
            // earlier is withdrawn: it is reported again if it shows again.
            silentChecks = 0
            guard isStalled else { return .none }
            isStalled = false
            return .recovered
        }
        silentChecks += 1
        guard silentChecks >= Self.checksBeforeStalled, !isStalled else { return .none }
        isStalled = true
        return .stalled
    }
}
