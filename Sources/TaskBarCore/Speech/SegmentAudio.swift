import Foundation

/// The audio of one finished segment, cut out of a source's ring and divided into the pieces one
/// request carries.
public struct SegmentAudio: Sendable, Equatable {
    public enum Refusal: String, Error, Sendable, Equatable {
        /// The ring no longer holds all of it (a segment that took long to finalize), or the times
        /// are not usable. Nothing partial is sent: half a sentence would replace the whole.
        case unavailable
        /// Too short to be a phrase: a request for it would be answered with a guess.
        case tooShort
        /// Nothing in it but silence (a muted microphone, a dead source).
        case silent
    }

    /// 16 kHz mono, in order, none silent. Each piece is at most `SegmentAudio.pieceSeconds` long, plus
    /// a last scrap shorter than `SpeechChunker.minimumTailSeconds` that was joined to the one before.
    public var pieces: [[Int16]]
    public var sampleRate: Int

    public var seconds: TimeInterval {
        Double(pieces.reduce(0) { $0 + $1.count }) / Double(sampleRate)
    }

    /// The longest piece, in seconds, that a live request carries.
    public static let pieceSeconds: TimeInterval = 10
    /// Speech starts a little before the first word the recogniser timed and ends a little after
    /// the last, and a word cut at either end is a word misheard.
    public static let leadSeconds: TimeInterval = 0.25
    public static let tailSeconds: TimeInterval = 0.3
    /// Shorter than this is a cough or a click.
    public static let minimumSeconds: TimeInterval = 0.4

    /// Cuts `start...end` (meeting time) out of `ring`, with a little room each side.
    public static func cut(
        from ring: AudioRing,
        start: TimeInterval,
        end: TimeInterval
    ) -> Result<SegmentAudio, Refusal> {
        guard end - start >= minimumSeconds else { return .failure(end > start ? .tooShort : .unavailable) }
        // The speech itself must be there; the room around it is taken where there is any.
        guard ring.slice(from: start, to: end) != nil else { return .failure(.unavailable) }
        let from = max(start - leadSeconds, ring.startTime)
        let to = min(end + tailSeconds, ring.endTime)
        guard let samples = ring.slice(from: from, to: to) else { return .failure(.unavailable) }

        let peak = samples.withUnsafeBufferPointer { AudioLevel.peak($0) }
        guard AudioLevel.isAudible(peak: peak) else { return .failure(.silent) }

        let pieces = audible(
            SpeechChunker.ranges(of: samples, sampleRate: ring.sampleRate, maximumSeconds: pieceSeconds)
                .map { Array(samples[$0]) }
        )
        // The whole of it was audible, but no piece is: nothing to send.
        guard !pieces.isEmpty else { return .failure(.silent) }
        return .success(SegmentAudio(pieces: pieces, sampleRate: ring.sampleRate))
    }

    /// The pieces that have anything in them. One below the level the recording meters call silence
    /// (a muted source, a stretch of digital zeros) has no speech for the model to hear, and the model
    /// would answer it with a guess, which would end up in the text.
    public static func audible(_ pieces: [[Int16]]) -> [[Int16]] {
        pieces.filter { piece in
            AudioLevel.isAudible(peak: piece.withUnsafeBufferPointer { AudioLevel.peak($0) })
        }
    }
}
