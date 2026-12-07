import Foundation
@testable import TaskBarCore

/// Builders shared by the meeting tests.
enum MeetingFixture {
    /// A segment. With `timed` the words get evenly spread times inside `start...end`, the way a
    /// recogniser reports them; without it `words` is empty and times have to be interpolated.
    static func segment(
        _ speaker: MeetingSpeaker,
        _ sequence: Int,
        _ start: TimeInterval,
        _ end: TimeInterval,
        _ text: String,
        timed: Bool = true,
        language: MeetingLanguage = .englishUS
    ) -> TranscriptSegment {
        var words: [TimedWord] = []
        if timed {
            let pieces = text.split(separator: " ").map(String.init)
            let slot = (end - start) / Double(max(pieces.count, 1))
            words = pieces.enumerated().map { index, piece in
                TimedWord(start: start + slot * Double(index), end: start + slot * Double(index + 1), text: piece)
            }
        }
        return TranscriptSegment(
            speaker: speaker, sequence: sequence, start: start, end: end,
            text: text, language: language, words: words
        )
    }

    static func me(_ sequence: Int, _ start: TimeInterval, _ end: TimeInterval, _ text: String, timed: Bool = true) -> TranscriptSegment {
        segment(.me, sequence, start, end, text, timed: timed)
    }

    static func them(_ sequence: Int, _ start: TimeInterval, _ end: TimeInterval, _ text: String, timed: Bool = true) -> TranscriptSegment {
        segment(.them, sequence, start, end, text, timed: timed)
    }

    /// Segments as the filter reports them when nothing was hidden.
    static func kept(_ segments: [TranscriptSegment]) -> [FilteredSegment] {
        segments.map { FilteredSegment(segment: $0, disposition: .kept) }
    }

    static let header = MeetingJournalHeader(
        id: UUID(uuidString: "11111111-2222-3333-4444-555555555555") ?? UUID(),
        startedAt: referenceDate,
        languages: [.me: .portugueseBrazil, .them: .englishUS]
    )

    /// A deterministic shuffle, so a failing order can be reproduced.
    static func shuffled<T>(_ items: [T], seed: UInt64) -> [T] {
        var generator = SplitMix64(state: seed)
        return items.shuffled(using: &generator)
    }
}

/// A small seeded generator (SplitMix64), because the system one cannot be replayed.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
