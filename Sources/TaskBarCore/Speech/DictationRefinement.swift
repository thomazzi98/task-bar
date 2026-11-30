import Foundation

/// Rewriting what a dictation wrote, once Whisper has heard it, without ever overwriting the person.
public enum DictationRefinement {
    /// The longest piece one request carries. Dictation is sent once the person has stopped, so
    /// nothing waits on a short piece, and the model reads a 30 s window at most.
    public static let pieceSeconds: TimeInterval = 25
    /// The most audio kept for a dictation. A longer one is left as Apple wrote it: ten minutes of
    /// 16 kHz audio is under 20 MB of memory, and a piece of it is never sent without the rest.
    public static let maximumSeconds: TimeInterval = 600
    /// Shorter than this is a cough, or a word the recogniser already has right.
    public static let minimumSeconds: TimeInterval = 0.6

    /// The pieces of what was dictated, cut at the quietest points near the limit, without a scrap
    /// at the end and without the ones that are silent.
    public static func pieces(of samples: [Int16], sampleRate: Int = 16_000) -> [[Int16]] {
        SegmentAudio.audible(
            SpeechChunker.ranges(of: samples, sampleRate: sampleRate, maximumSeconds: pieceSeconds)
                .map { Array(samples[$0]) }
        )
    }

    /// The field with the refined words where the dictated ones are, or nil when the field is not
    /// exactly what dictation left in it: the person edited the words, or anything else in the field,
    /// in the meantime, and what they did is theirs.
    ///
    /// - Parameters:
    ///   - head, tail: What the field held before and after the place the words went.
    ///   - live: The words dictation wrote last, which are in `current` if nothing was changed.
    ///   - current: What the field holds now.
    public static func replacing(
        live: String,
        with refined: String,
        head: String,
        tail: String,
        singleLine: Bool,
        in current: String
    ) -> DictationText.Composition? {
        let written = DictationText.compose(head: head, spoken: live, tail: tail, singleLine: singleLine)
        guard current == written.text else { return nil }
        return DictationText.compose(head: head, spoken: refined, tail: tail, singleLine: singleLine)
    }
}
