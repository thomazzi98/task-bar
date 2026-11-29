import Foundation

/// What becomes of a recording that has just been stopped.
///
/// A first move for a newcomer is a fifteen-second "is it hearing me?" test, so a short recording is
/// not thrown away for being short: it is thrown away only when it came to nothing, meaning
/// almost no words and nothing asked or shown. A long one is kept even when no word was
/// transcribed (the other side was silent and the microphone muted, say), because it may still hold
/// screenshots, context files and questions, and deleting forty minutes of a meeting for a
/// transcript that came out empty is not a decision to make for the person.
public enum RecordingVerdict: Equatable, Sendable {
    /// Short, with next to nothing said and nothing else in it: remove the meeting's folder.
    case discard
    /// Save the meeting as ended. `hasTranscript` is whether anything was transcribed; without it
    /// there is nothing to summarise. `isShort` is a recording under the minimum, which is saved
    /// but not worth a summary.
    case keep(hasTranscript: Bool, isShort: Bool)

    /// A recording shorter than this is not summarised, and is discarded when it also came to nothing.
    public static let minimumDuration: TimeInterval = 20
    /// A short recording with fewer words than this, and no answers or screenshots, came to nothing.
    public static let minimumWordCount = 5

    /// - Parameters:
    ///   - wordCount: Words in the transcript, echo-filtered.
    ///   - answerCount: Requests to the assistant that produced an answer.
    ///   - screenshotCount: Screenshots taken during the meeting.
    ///   - screenRecordingCount: Screen recordings made during it. One is a file the person asked
    ///     for, and goes with the meeting's folder: it is never thrown away for the words around it.
    public static func decide(
        duration: TimeInterval,
        wordCount: Int,
        answerCount: Int,
        screenshotCount: Int,
        screenRecordingCount: Int = 0
    ) -> RecordingVerdict {
        let isShort = duration < minimumDuration
        if isShort, wordCount < minimumWordCount, answerCount == 0, screenshotCount == 0, screenRecordingCount == 0 {
            return .discard
        }
        return .keep(hasTranscript: wordCount > 0, isShort: isShort)
    }

    /// The meeting is saved and there is a transcript to work from.
    public var hasTranscript: Bool {
        if case .keep(let hasTranscript, _) = self { return hasTranscript }
        return false
    }

    /// The meeting is saved and worth a summary: it has a transcript and is not under the minimum.
    public var isWorthSummarizing: Bool {
        if case .keep(let hasTranscript, let isShort) = self { return hasTranscript && !isShort }
        return false
    }

    /// What the person is told when the recording ends without a summary, or nil when there is
    /// nothing to say because a summary follows or the recording was simply a normal one.
    public var toast: String? {
        switch self {
        case .discard: "Nothing was said, so the recording was discarded."
        case .keep(let hasTranscript, let isShort):
            if !hasTranscript { "Nothing was transcribed. The meeting is saved." }
            else if isShort { "Saved. It is too short to summarize." }
            else { nil }
        }
    }
}
