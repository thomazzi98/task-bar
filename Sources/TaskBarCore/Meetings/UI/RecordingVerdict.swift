import Foundation

/// What becomes of a recording that has just been stopped.
///
/// Only a short recording that came to nothing is thrown away. A long one is kept even when no word
/// was transcribed (the other side was silent and the microphone muted, say), because it may still
/// hold screenshots, context files and questions, and deleting forty minutes of a meeting for a
/// transcript that came out empty is not a decision to make for the person.
public enum RecordingVerdict: Equatable, Sendable {
    /// Under the minimum and nothing else came of it: remove the meeting's folder.
    case discard
    /// Save the meeting as ended. `hasTranscript` is whether anything was transcribed; without it
    /// there is nothing to summarise.
    case keep(hasTranscript: Bool)

    /// A recording shorter than this is discarded, however much noise it caught, unless the
    /// person used the assistant during it.
    public static let minimumDuration: TimeInterval = 20

    /// - Parameters:
    ///   - wordCount: Words in the transcript, echo-filtered.
    ///   - answerCount: Requests to the assistant that produced an answer.
    ///   - screenshotCount: Screenshots taken during the meeting.
    public static func decide(
        duration: TimeInterval,
        wordCount: Int,
        answerCount: Int,
        screenshotCount: Int
    ) -> RecordingVerdict {
        let hasTranscript = wordCount > 0
        if duration < minimumDuration, answerCount == 0, screenshotCount == 0 { return .discard }
        return .keep(hasTranscript: hasTranscript)
    }

    /// The meeting is saved and there is a transcript to work from.
    public var hasTranscript: Bool {
        if case .keep(let hasTranscript) = self { return hasTranscript }
        return false
    }
}
