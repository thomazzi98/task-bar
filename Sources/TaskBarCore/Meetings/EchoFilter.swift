import Foundation

/// A segment after the echo filter has looked at it.
public struct FilteredSegment: Sendable, Equatable {
    public enum Disposition: Sendable, Equatable {
        /// Shown as recognised.
        case kept
        /// Part of it was an echo. `segment` already holds only the part that was kept.
        case trimmed
        /// All of it was an echo of the other source. Not shown, not sent anywhere.
        case hidden
        /// Looks like real speech for now, but the other source may still produce words that
        /// would turn it into an echo, so it is not final yet.
        case pending
    }

    /// For `.trimmed`, the text, times and words are already those of the part that was kept.
    public var segment: TranscriptSegment
    public var disposition: Disposition

    public init(segment: TranscriptSegment, disposition: Disposition) {
        self.segment = segment
        self.disposition = disposition
    }

    public var isHidden: Bool { disposition == .hidden }
}

/// Hides, from the "Me" channel only, the words that are an echo of "Them".
///
/// The microphone hears the loudspeakers, so whatever the other side says comes back through
/// "Me", recognised a little differently and a moment later. Echo cancellation would need the
/// audio; this works on the recognised words and their times, which is all that survives to this
/// point and is enough to tell an echo from someone who merely says the same word.
///
/// Filtering is a *view*: nothing is deleted. The journal keeps every segment, so a better filter
/// can be applied to an old meeting. "Them" is never touched.
public struct EchoFilter: Sendable {
    /// The thresholds. They are measured guesses, so they are named and settable rather than
    /// buried in the algorithm.
    public struct Options: Sendable {
        /// A "Me" word can echo a "Them" word when `me.time - them.time` lies in
        /// `earliestOffset...latestOffset`. The loudspeaker is heard slightly after the tap, and
        /// recognition times jitter in both directions.
        public var earliestOffset: TimeInterval = -1.0
        public var latestOffset: TimeInterval = 2.5

        /// Segments with this many words or fewer are judged by a stricter rule: every word must
        /// match inside `shortEarliestOffset...shortLatestOffset`. Two common words are too easy to
        /// match by chance to hide them on the loose window.
        public var shortSegmentWords = 2
        public var shortEarliestOffset: TimeInterval = -0.5
        public var shortLatestOffset: TimeInterval = 1.5

        /// A longer segment is hidden when at least this many words match, and at least
        /// `hideMinimumRatio` of them.
        public var hideMinimumMatches = 3
        public var hideMinimumRatio = 0.7

        /// Otherwise an echo at the start or the end of the segment is cut off when the run
        /// holds at least this many matches and they make up at least `trimMinimumDensity` of it.
        public var trimMinimumMatches = 4
        public var trimMinimumDensity = 0.8

        /// A segment that would be kept stays `pending` until the "Them" channel is known to be
        /// finished this many seconds past its end.
        public var settleMargin: TimeInterval = 3.0

        public init() {}
    }

    public let options: Options

    public init(options: Options = .init()) {
        self.options = options
    }

    /// One result per input segment, in the input order. The decision for a segment depends only on
    /// the set of segments, never on the order they arrived in.
    ///
    /// `themFinalizedThrough` is the meeting time up to which "Them" has no more results coming;
    /// `nil` means the recording is over and everything is settled.
    public func apply(to segments: [TranscriptSegment], themFinalizedThrough: TimeInterval?) -> [FilteredSegment] {
        var vocabulary = Vocabulary()

        var reference: [ReferenceWord] = []
        for segment in segments where segment.speaker == .them {
            for token in tokens(of: segment, vocabulary: &vocabulary).tokens {
                reference.append(ReferenceWord(word: token.word, time: token.start))
            }
        }
        // The word id breaks ties so that the order is the same however the segments arrived.
        reference.sort { ($0.time, $0.word) < ($1.time, $1.word) }

        return segments.map { segment in
            guard segment.speaker == .me else { return FilteredSegment(segment: segment, disposition: .kept) }
            let decision = decide(segment, reference: reference, vocabulary: &vocabulary)
            switch decision {
            case .hidden:
                return FilteredSegment(segment: segment, disposition: .hidden)
            case .trimmed(let kept):
                return FilteredSegment(segment: kept, disposition: .trimmed)
            case .kept:
                let isSettled = themFinalizedThrough.map { $0 >= segment.end + options.settleMargin } ?? true
                return FilteredSegment(segment: segment, disposition: isSettled ? .kept : .pending)
            }
        }
    }

    // MARK: Decision

    private enum Decision {
        case kept
        case hidden
        case trimmed(TranscriptSegment)
    }

    private func decide(_ segment: TranscriptSegment, reference: [ReferenceWord], vocabulary: inout Vocabulary) -> Decision {
        let tokenized = tokens(of: segment, vocabulary: &vocabulary)
        let words = tokenized.tokens
        guard !words.isEmpty else { return .kept }

        // Only reference words that could pair with some word of this segment matter.
        let earliest = words.map(\.start).min() ?? 0
        let latest = words.map(\.start).max() ?? 0
        let candidates = Self.slice(
            of: reference,
            from: earliest - options.latestOffset,
            through: latest - options.earliestOffset
        )
        guard !candidates.isEmpty else { return .kept }

        if words.count <= options.shortSegmentWords {
            let matched = align(words, with: candidates, offsets: options.shortEarliestOffset...options.shortLatestOffset)
            return matched.allSatisfy { $0 } ? .hidden : .kept
        }

        let matched = align(words, with: candidates, offsets: options.earliestOffset...options.latestOffset)
        let matchCount = matched.filter { $0 }.count
        if matchCount >= options.hideMinimumMatches, Double(matchCount) / Double(words.count) >= options.hideMinimumRatio {
            return .hidden
        }
        return trim(segment, tokenized: tokenized, matched: matched)
    }

    /// Cuts an echo off the start and/or the end of a segment, keeping what the user said around it.
    private func trim(_ segment: TranscriptSegment, tokenized: Tokenized, matched: [Bool]) -> Decision {
        let count = matched.count

        // The longest leading run that ends on a match and is dense enough.
        var dropFront = 0
        var matches = 0
        for index in 0..<count where matched[index] {
            matches += 1
            if matches >= options.trimMinimumMatches, Double(matches) / Double(index + 1) >= options.trimMinimumDensity {
                dropFront = index + 1
            }
        }
        // The same from the other end.
        var keepEnd = count
        matches = 0
        for index in stride(from: count - 1, through: 0, by: -1) where matched[index] {
            matches += 1
            if matches >= options.trimMinimumMatches, Double(matches) / Double(count - index) >= options.trimMinimumDensity {
                keepEnd = index
            }
        }

        guard dropFront > 0 || keepEnd < count else { return .kept }
        // Two runs that meet leave nothing behind, which is the same as hiding the whole segment.
        guard dropFront < keepEnd else { return .hidden }

        let tokens = tokenized.tokens
        let firstUnit = tokens[dropFront].unit
        let lastUnit = tokens[keepEnd - 1].unit
        let units = Array(tokenized.units[firstUnit...lastUnit])

        var kept = segment
        // The cut is made on the live recogniser's words, so what is kept is its text. A second
        // pass's text covers the echo too and cannot be cut by those words.
        kept.refinement = nil
        kept.text = units.joined(separator: " ")
        kept.words = segment.words.isEmpty ? [] : Array(segment.words[firstUnit...lastUnit])
        if let first = kept.words.first, let last = kept.words.last {
            kept.start = first.start
            kept.end = last.end
        } else {
            kept.start = tokens[dropFront].start
            kept.end = tokens[keepEnd - 1].end
        }
        return .trimmed(kept)
    }

    /// The reference words whose time lies in `lower...upper`, by binary search on the sorted array.
    private static func slice(
        of reference: [ReferenceWord],
        from lower: TimeInterval,
        through upper: TimeInterval
    ) -> ArraySlice<ReferenceWord> {
        func firstIndex(where isPast: (ReferenceWord) -> Bool) -> Int {
            var low = 0
            var high = reference.count
            while low < high {
                let middle = (low + high) / 2
                if isPast(reference[middle]) { high = middle } else { low = middle + 1 }
            }
            return low
        }
        let start = firstIndex { $0.time >= lower }
        let end = firstIndex { $0.time > upper }
        return reference[start..<max(start, end)]
    }

    // MARK: Alignment

    /// Longest common subsequence of the segment's words and the reference words, where two words
    /// may pair only when they are the same word *and* their times are within `offsets`.
    /// Returns which of the segment's words were matched.
    private func align(
        _ words: [Token],
        with reference: ArraySlice<ReferenceWord>,
        offsets: ClosedRange<TimeInterval>
    ) -> [Bool] {
        let rows = words.count
        let reference = Array(reference)
        let columns = reference.count
        guard rows > 0, columns > 0 else { return [Bool](repeating: false, count: rows) }

        func pairs(_ row: Int, _ column: Int) -> Bool {
            guard words[row].word == reference[column].word else { return false }
            return offsets.contains(words[row].start - reference[column].time)
        }

        let width = columns + 1
        var table = [Int32](repeating: 0, count: (rows + 1) * width)
        for row in 1...rows {
            for column in 1...columns {
                var best = max(table[(row - 1) * width + column], table[row * width + column - 1])
                if pairs(row - 1, column - 1) {
                    best = max(best, table[(row - 1) * width + column - 1] + 1)
                }
                table[row * width + column] = best
            }
        }

        var matched = [Bool](repeating: false, count: rows)
        var row = rows
        var column = columns
        while row > 0, column > 0 {
            let here = table[row * width + column]
            if pairs(row - 1, column - 1), here == table[(row - 1) * width + column - 1] + 1 {
                matched[row - 1] = true
                row -= 1
                column -= 1
            } else if table[(row - 1) * width + column] >= table[row * width + column - 1] {
                row -= 1
            } else {
                column -= 1
            }
        }
        return matched
    }

    // MARK: Tokens

    private struct Token {
        var word: Int
        var start: TimeInterval
        var end: TimeInterval
        /// The word (or whitespace-separated piece of text) this token came from, so a trimmed
        /// segment can be rebuilt from the original spelling.
        var unit: Int
    }

    private struct Tokenized {
        var tokens: [Token]
        /// The spelling of each unit, in order.
        var units: [String]
    }

    private struct ReferenceWord {
        var word: Int
        var time: TimeInterval
    }

    /// Assigns each distinct normalised word a small integer, so the alignment compares integers,
    /// and remembers how each spelling normalises, because the same few thousand words repeat all
    /// meeting long and Foundation's folding is not cheap.
    private struct Vocabulary {
        private var ids: [String: Int] = [:]
        private var normalised: [String: [Int]] = [:]

        mutating func words(in text: String) -> [Int] {
            if let known = normalised[text] { return known }
            var result: [Int] = []
            for piece in EchoFilter.normalizedWords(in: text) {
                if let id = ids[piece] {
                    result.append(id)
                } else {
                    let id = ids.count
                    ids[piece] = id
                    result.append(id)
                }
            }
            normalised[text] = result
            return result
        }
    }

    private func tokens(of segment: TranscriptSegment, vocabulary: inout Vocabulary) -> Tokenized {
        let hasTimes = !segment.words.isEmpty
        var units: [String] = []
        var tokens: [Token] = []

        func add(_ text: String, start: TimeInterval?, end: TimeInterval?) {
            let unit = units.count
            units.append(text)
            let ids = vocabulary.words(in: text)
            for (position, id) in ids.enumerated() {
                var token = Token(word: id, start: 0, end: 0, unit: unit)
                if let start, let end {
                    // A unit that splits into several words (e-mail) shares its time span.
                    let share = (end - start) / Double(ids.count)
                    token.start = start + share * Double(position)
                    token.end = start + share * Double(position + 1)
                }
                tokens.append(token)
            }
        }

        if hasTimes {
            for word in segment.words { add(word.text, start: word.start, end: word.end) }
        } else {
            for piece in segment.recognizedText.split(whereSeparator: \.isWhitespace) {
                add(String(piece), start: nil, end: nil)
            }
            // No word times: spread the words evenly over the segment.
            let slot = (segment.end - segment.start) / Double(max(tokens.count, 1))
            for index in tokens.indices {
                tokens[index].start = segment.start + slot * Double(index)
                tokens[index].end = segment.start + slot * Double(index + 1)
            }
        }
        return Tokenized(tokens: tokens, units: units)
    }

    /// Lowercases, folds diacritics and splits on anything that is not a letter or a digit.
    /// Apostrophes are dropped rather than split on, so "don't" and "dont" agree.
    static func normalizedWords(in text: String) -> [String] {
        let isASCII = text.utf8.allSatisfy { $0 < 0x80 }
        let folded = isASCII
            ? text.lowercased()
            : text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)

        var words: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars {
            if scalar == "'" || scalar == "\u{2019}" || scalar == "\u{02BC}" { continue }
            if CharacterSet.alphanumerics.contains(scalar) {
                current.append(scalar)
            } else if !current.isEmpty {
                words.append(String(current))
                current = String.UnicodeScalarView()
            }
        }
        if !current.isEmpty { words.append(String(current)) }
        return words
    }
}
