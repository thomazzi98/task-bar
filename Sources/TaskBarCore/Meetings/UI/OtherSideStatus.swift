import Foundation

/// Whether the other side of the call is being heard, as the panel says it.
///
/// A call that has not started yet, or in which the other side has not spoken, looks exactly like
/// one whose audio is not being captured: both give silence. Telling the person something is wrong
/// is only fair once the microphone has produced speech (so the call is plainly under way) and a
/// whole minute has passed with nothing from the Mac's audio. Until then the panel only says it is
/// waiting, without a button and without alarm.
public enum OtherSideStatus: Equatable, Sendable {
    /// Nothing has come from the Mac's audio yet, and that is not yet a reason to worry.
    case waiting
    /// The microphone has spoken and the Mac's audio has stayed silent for a minute.
    case silent
    /// Something has come from the Mac's audio.
    case heard

    /// Seconds without anything from the Mac's audio, once the microphone has spoken, after which
    /// the panel says the other side is not being transcribed.
    public static let minimumSilence: TimeInterval = 60

    public static func evaluate(heardThem: Bool, microphoneHasSpoken: Bool, elapsed: TimeInterval) -> OtherSideStatus {
        if heardThem { return .heard }
        return microphoneHasSpoken && elapsed >= minimumSilence ? .silent : .waiting
    }

    public static let waitingText = "Waiting for the other side…"
    public static let silentText = "Nothing is coming from this Mac's audio. The other side is not being transcribed."
}
