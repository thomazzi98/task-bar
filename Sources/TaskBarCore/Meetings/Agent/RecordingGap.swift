import Foundation

/// A moment when a source of the transcript stopped or started again, which the transcript cannot
/// show by itself: it only has lines for what was heard, so a stretch with no "Me" lines reads the
/// same whether the user was silent or the microphone was not being transcribed.
public enum RecordingGap: Sendable, Equatable {
    case microphoneStopped(at: TimeInterval)
    case microphoneResumed(at: TimeInterval)
    case paused(at: TimeInterval)
    case resumed(at: TimeInterval)

    /// The assistant is told only about the latest few, so a meeting whose microphone is switched
    /// on and off all the time does not grow a note nobody reads.
    public static let noteLimit = 8

    /// One plain sentence, in the assistant's own language.
    public var sentence: String {
        switch self {
        case .microphoneStopped(let time):
            "From \(TranscriptMarkdown.timecode(time)) the user's microphone is no longer transcribed: Me lines stop there, which does not mean the user said nothing."
        case .microphoneResumed(let time):
            "From \(TranscriptMarkdown.timecode(time)) the user's microphone is transcribed again."
        case .paused(let time):
            "From \(TranscriptMarkdown.timecode(time)) the meeting is paused: nothing from either side is transcribed until it resumes, which does not mean nothing was said."
        case .resumed(let time):
            "From \(TranscriptMarkdown.timecode(time)) the meeting is being transcribed again."
        }
    }
}
