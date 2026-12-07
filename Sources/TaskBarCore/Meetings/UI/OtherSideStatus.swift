import Foundation

/// Whether the other side of the call is being heard, as the panel says it.
///
/// A call that has not started yet, or in which the other side has not spoken, looks exactly like
/// one whose audio is not being captured: both give silence. Telling the person something is wrong
/// is only fair once the microphone has produced speech (so the call is plainly under way) and a
/// whole minute of the Mac's audio has been delivered without anything in it. Until then the panel
/// only says it is waiting, without a button and without alarm.
///
/// The minute is counted in audio that arrived, not on the clock. macOS calls a process tap back
/// only while some process is playing (`SystemAudioWatch` has the measurement), so a Mac that is
/// quiet delivers nothing at all, which is normal: a recording started before the call, or while
/// talking to someone in the room. A capture that macOS blocked is different: it delivers silent
/// buffers for as long as the call plays, so a minute of them is the sign.
public enum OtherSideStatus: Equatable, Sendable {
    /// Nothing has come from the Mac's audio yet, and that is not yet a reason to worry.
    case waiting
    /// The microphone has spoken and the Mac's audio has stayed silent for a minute.
    case silent
    /// Something has come from the Mac's audio.
    case heard

    /// Seconds of Mac audio that must have been delivered, all of it silent, once the microphone has
    /// spoken, before the panel says the other side is not being transcribed.
    public static let minimumSilence: TimeInterval = 60

    /// - Parameter macAudioSeconds: How much audio the Mac's output source has delivered to the
    ///   recorder so far, silent or not. Not the time the recording has been running.
    public static func evaluate(heardThem: Bool, microphoneHasSpoken: Bool, macAudioSeconds: TimeInterval) -> OtherSideStatus {
        if heardThem { return .heard }
        return microphoneHasSpoken && macAudioSeconds >= minimumSilence ? .silent : .waiting
    }

    public static let waitingText = "Waiting for the other side…"
    public static let silentText = "Nothing is coming from this Mac's audio. The other side is not being transcribed."
}
