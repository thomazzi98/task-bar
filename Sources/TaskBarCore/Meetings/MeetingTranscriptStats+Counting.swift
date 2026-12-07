import Foundation

extension TranscriptSegment {
    /// The words in this segment: what the recogniser timed, or the text split on whitespace when
    /// it timed none (a hand-edited journal, a recogniser that returned plain text). A refined
    /// segment is counted from the text that stands, since the timed words are the replaced ones.
    public var wordCount: Int {
        words.isEmpty || refinement != nil ? text.split(whereSeparator: \.isWhitespace).count : words.count
    }
}

extension MeetingTranscriptStats {
    /// The counters of a transcript, over what it shows: the echo filter has already run, and a
    /// segment it hid (the microphone hearing the other side from the speakers) is not part of the
    /// meeting. This is the one rule for "how many words": it decides whether a recording is kept
    /// (`RecordingVerdict`), whether a meeting can be summarised and continued, and what the lists show.
    public init(visibleIn filtered: [FilteredSegment], durationSeconds: TimeInterval) {
        let visible = filtered.filter { !$0.isHidden }
        let refined = visible.compactMap(\.segment.refinement)
        self.init(
            segments: visible.count,
            words: visible.reduce(0) { $0 + $1.segment.wordCount },
            durationSeconds: durationSeconds,
            refinedSegments: refined.count,
            refinedBy: refined.first?.engine
        )
    }

    /// The counters of a journal read back from disk (a meeting that was rebuilt, or recovered
    /// after a crash), with the echo filter applied as it is for `transcript.md`, so the number is
    /// the same as the one the recording would have reported.
    public init(journal: MeetingJournal) {
        self.init(
            visibleIn: EchoFilter().apply(to: journal.segments, themFinalizedThrough: nil),
            durationSeconds: journal.duration
        )
    }
}
