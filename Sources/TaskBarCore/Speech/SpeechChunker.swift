import Foundation

/// Cuts a stretch of speech into pieces a request can carry, at the quietest points near the limit
/// so a word is not split in the middle.
///
/// A request costs about a second whatever its length and about 0.02 s more per second of audio,
/// and the model reads a 30 s window at most, so pieces of up to ten seconds are the live size and
/// up to 25 are what dictation sends once it has stopped.
public enum SpeechChunker {
    /// A last piece shorter than this is not sent on its own: the model answers a fraction of a second
    /// of audio with a guess ("Obrigado.", "Thank you."), and the guess would be added to the text.
    public static let minimumTailSeconds: TimeInterval = 1.5

    /// Half-open ranges of sample indexes that together cover `0..<count` in order.
    ///
    /// A piece ends at the quietest 20 ms of the last `searchSeconds` before its limit. A stretch
    /// that fits in one piece comes back as one. What is left after the last cut joins the piece
    /// before it when it is shorter than `minimumTailSeconds`, so that piece may be that much longer
    /// than `maximumSeconds` and nothing is shorter.
    public static func ranges(
        of samples: [Int16],
        sampleRate: Int = 16_000,
        maximumSeconds: TimeInterval = 10,
        searchSeconds: TimeInterval = 3,
        minimumTailSeconds: TimeInterval = SpeechChunker.minimumTailSeconds
    ) -> [Range<Int>] {
        guard !samples.isEmpty else { return [] }
        let limit = max(Int(maximumSeconds * Double(sampleRate)), 1)
        let search = min(Int(searchSeconds * Double(sampleRate)), limit / 2)
        let frame = max(sampleRate / 50, 1)

        var ranges: [Range<Int>] = []
        var start = 0
        while samples.count - start > limit {
            let cut = quietestPoint(in: samples, from: start + limit - search, to: start + limit, frame: frame)
            ranges.append(start..<cut)
            start = cut
        }
        ranges.append(start..<samples.count)

        let scrap = Int(minimumTailSeconds * Double(sampleRate))
        if ranges.count > 1, let last = ranges.last, last.count < scrap {
            ranges.removeLast()
            ranges[ranges.count - 1] = ranges[ranges.count - 1].lowerBound..<last.upperBound
        }
        return ranges
    }

    /// The middle of the quietest `frame` samples between `lower` and `upper`. Of equal frames the
    /// later wins, which keeps the pieces long.
    private static func quietestPoint(in samples: [Int16], from lower: Int, to upper: Int, frame: Int) -> Int {
        let lower = max(lower, frame)
        let upper = min(upper, samples.count)
        guard upper - lower > frame else { return upper }

        // Energy of a sliding window, kept as a running sum of squares.
        var energy = 0.0
        for index in (lower - frame / 2)..<(lower - frame / 2 + frame) {
            energy += square(samples[index])
        }
        var best = energy
        var bestCentre = lower
        var centre = lower
        while centre + frame / 2 + 1 < upper {
            let leaving = centre - frame / 2
            let entering = centre - frame / 2 + frame
            energy += square(samples[entering]) - square(samples[leaving])
            centre += 1
            if energy <= best {
                best = energy
                bestCentre = centre
            }
        }
        return bestCentre
    }

    private static func square(_ sample: Int16) -> Double {
        let value = Double(sample)
        return value * value
    }
}
