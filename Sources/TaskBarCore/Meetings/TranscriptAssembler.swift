import Foundation

/// A stretch of one person (or one side) talking, built from one or more segments.
public struct SpeakerTurn: Sendable, Equatable, Identifiable {
    public var speaker: MeetingSpeaker
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
    public var segmentIDs: [String]
    /// Contains a "Me" segment whose echo decision is not settled yet, so the text may still change.
    public var isPending: Bool
    /// Stable while the turn grows at its end: the id of its first segment.
    public var id: String

    public init(
        speaker: MeetingSpeaker,
        start: TimeInterval,
        end: TimeInterval,
        text: String,
        segmentIDs: [String],
        isPending: Bool,
        id: String
    ) {
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
        self.segmentIDs = segmentIDs
        self.isPending = isPending
        self.id = id
    }
}

/// Turns the filtered segments of both sources into one readable conversation.
public enum TranscriptAssembler {
    /// Orders by start time (ties: "Them" before "Me", then sequence) and merges neighbouring
    /// segments of the same speaker into one turn while the gap between them is at most
    /// `maximumGap` and the merged turn stays within `maximumTurnDuration`.
    ///
    /// Hidden segments are left out. The result depends only on the set of segments: the two
    /// sources finalize at different speeds, so segments arrive out of order and a later arrival
    /// can slot in anywhere.
    public static func turns(
        from segments: [FilteredSegment],
        maximumGap: TimeInterval = 2.5,
        maximumTurnDuration: TimeInterval = 90
    ) -> [SpeakerTurn] {
        let visible = segments.filter { item in
            !item.isHidden && !item.segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let ordered = visible.sorted { lhs, rhs in
            let (a, b) = (lhs.segment, rhs.segment)
            if a.start != b.start { return a.start < b.start }
            if a.speaker != b.speaker { return a.speaker == .them }
            if a.sequence != b.sequence { return a.sequence < b.sequence }
            if a.end != b.end { return a.end < b.end }
            return a.text < b.text
        }

        var turns: [SpeakerTurn] = []
        for item in ordered {
            let segment = item.segment
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let isPending = item.disposition == .pending

            if var turn = turns.last,
               turn.speaker == segment.speaker,
               segment.start - turn.end <= maximumGap,
               max(turn.end, segment.end) - turn.start <= maximumTurnDuration {
                turn.end = max(turn.end, segment.end)
                turn.text += " " + text
                turn.segmentIDs.append(segment.id)
                turn.isPending = turn.isPending || isPending
                turns[turns.count - 1] = turn
            } else {
                turns.append(SpeakerTurn(
                    speaker: segment.speaker,
                    start: segment.start,
                    end: segment.end,
                    text: text,
                    segmentIDs: [segment.id],
                    isPending: isPending,
                    id: segment.id
                ))
            }
        }
        return turns
    }
}
