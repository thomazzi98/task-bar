import Foundation

/// Which segments the agent has already been sent: per speaker, the highest sequence delivered.
///
/// Persisted in `meeting.json`, so a resumed meeting continues where the conversation with the
/// model left off instead of resending (and paying for) the whole transcript.
public struct TranscriptCursor: Codable, Sendable, Equatable {
    /// Keyed by `MeetingSpeaker.rawValue`. A missing speaker means nothing was sent for them.
    public var sentThrough: [String: Int]
    /// Per speaker, the sequences that were sent in the live recogniser's words while a second pass
    /// had not rewritten them yet. The next update corrects each of them that has been rewritten
    /// since, and forgets it. Empty, and not written, in a meeting without a second pass.
    public var sentUnrefined: [String: [Int]]

    public init() {
        sentThrough = [:]
        sentUnrefined = [:]
    }

    public init(sentThrough: [String: Int], sentUnrefined: [String: [Int]] = [:]) {
        self.sentThrough = sentThrough
        self.sentUnrefined = sentUnrefined
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sentThrough = (try? container.decodeIfPresent([String: Int].self, forKey: .sentThrough)) ?? [:]
        sentUnrefined = (try? container.decodeIfPresent([String: [Int]].self, forKey: .sentUnrefined)) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sentThrough, forKey: .sentThrough)
        if !sentUnrefined.isEmpty { try container.encode(sentUnrefined, forKey: .sentUnrefined) }
    }

    private enum CodingKeys: String, CodingKey {
        case sentThrough, sentUnrefined
    }
}

/// Builds what the meeting agent is told about the conversation, as it grows.
public enum MeetingTranscriptFormatter {
    /// The `<transcript_update>` block for every segment the cursor has not covered yet, as turns in
    /// time order, followed by one `<partial>` line per source for speech still being recognised.
    /// `text` is nil when there is nothing at all to say.
    ///
    /// With `now`, the meeting time of the request, the block says so (`now="12:34"`), and it is
    /// sent even when nothing new was said: "the last five minutes" has to count back from the
    /// moment of asking, which after a silence is well past the last line.
    ///
    /// No side effects: the returned cursor is what the caller stores once the agent has
    /// acknowledged the message, so a failed send is simply retried from the old cursor.
    ///
    /// - Hidden segments are never sent, but they advance the cursor: nobody needs them later.
    /// - A pending segment is neither sent nor skipped. The cursor stops at it for that speaker, even
    ///   when later segments are ready, because a cursor that jumped past it could never go back.
    /// - Partials never move the cursor; they are replaced by the segment that follows them.
    ///
    /// With `tracksRefinement`, a second recogniser rewrites segments a moment after they are final
    /// (`SegmentRefinement`). What is sent is always the best text there is at that moment, so no
    /// request waits for a rewrite; a segment sent before its rewrite arrived is remembered in the
    /// cursor, and the first update after the rewrite carries it again as a correction, when the
    /// words really changed. A correction is a line of its own, `[1:02] Them (earlier line, as heard
    /// better): ...`, and costs only the text of the lines that changed. A cursor that is already
    /// waiting for rewrites is corrected whether or not `tracksRefinement` is set.
    public static func update(
        segments: [FilteredSegment],
        cursor: TranscriptCursor,
        partials: [MeetingSpeaker: String],
        names: SpeakerNames,
        now: TimeInterval? = nil,
        tracksRefinement: Bool = false
    ) -> (text: String?, cursor: TranscriptCursor) {
        var advanced = cursor
        var fresh: [FilteredSegment] = []

        for speaker in MeetingSpeaker.allCases {
            let sentThrough = cursor.sentThrough[speaker.rawValue] ?? -1
            let candidates = segments
                .filter { $0.segment.speaker == speaker && $0.segment.sequence > sentThrough }
                .sorted { $0.segment.sequence < $1.segment.sequence }
            for item in candidates {
                if item.disposition == .pending { break }
                if isSendable(item) {
                    fresh.append(item)
                    if tracksRefinement, item.segment.refinement == nil {
                        advanced.sentUnrefined[speaker.rawValue, default: []].append(item.segment.sequence)
                    }
                }
                advanced.sentThrough[speaker.rawValue] = item.segment.sequence
            }
        }
        // Whatever is already waiting is looked at whether or not this update starts to wait for more:
        // the summary written after the meeting continues a conversation that was waiting.
        let corrections = tracksRefinement || !cursor.sentUnrefined.isEmpty
            ? Self.corrections(in: segments, cursor: cursor, advancing: &advanced)
            : []

        let safeNames = sanitised(names)
        let turns = TranscriptAssembler.turns(from: fresh)
        let partialLines = [MeetingSpeaker.them, .me].compactMap { speaker -> String? in
            guard let raw = partials[speaker] else { return nil }
            let text = MeetingTextTools.escapingAngleBrackets(MeetingTextTools.singleLine(raw))
            guard !text.isEmpty else { return nil }
            let name = safeNames.name(for: speaker).replacingOccurrences(of: "\"", with: "'")
            return "<partial speaker=\"\(name)\">\(text)</partial>"
        }
        guard !turns.isEmpty || !corrections.isEmpty || !partialLines.isEmpty || now != nil else { return (nil, advanced) }

        let range = turns.isEmpty ? nil : (
            from: TranscriptMarkdown.timecode(turns.map(\.start).min() ?? 0),
            to: TranscriptMarkdown.timecode(turns.map(\.end).max() ?? 0)
        )
        let text = block(
            turns: turns, corrections: corrections, range: range, now: now.map(TranscriptMarkdown.timecode),
            trailer: partialLines, names: safeNames
        )
        return (text, advanced)
    }

    /// How long a segment sent unrefined is waited for: its rewrite arrives within seconds, so after
    /// this much meeting time it never will, and the cursor stops remembering it.
    public static let correctionWindow: TimeInterval = 60

    /// What a corrected line says about itself, between the speaker and the colon. The assistant's
    /// instructions explain it too (`MeetingPrompt`), but a conversation started before they did
    /// still reads it right.
    public static let correctionNote = "earlier line, as heard better"

    /// The turns to correct, and the cursor with what was decided about each segment taken out: a
    /// segment that was rewritten (changed or not), hidden, or too old to be rewritten any more is
    /// settled, and one still waiting stays.
    private static func corrections(
        in segments: [FilteredSegment],
        cursor: TranscriptCursor,
        advancing advanced: inout TranscriptCursor
    ) -> [SpeakerTurn] {
        var changed: [FilteredSegment] = []
        for speaker in MeetingSpeaker.allCases {
            guard let waiting = cursor.sentUnrefined[speaker.rawValue], !waiting.isEmpty else { continue }
            let mine = segments.filter { $0.segment.speaker == speaker }
            let bySequence = Dictionary(mine.map { ($0.segment.sequence, $0) }, uniquingKeysWith: { first, _ in first })
            let latest = mine.map(\.segment.end).max() ?? 0

            var stillWaiting: [Int] = []
            for sequence in waiting {
                guard let item = bySequence[sequence], !item.isHidden else { continue }
                if let refinement = item.segment.refinement {
                    if SpeechText.differsMeaningfully(refinement.original, item.segment.text) { changed.append(item) }
                } else if latest - item.segment.end <= correctionWindow {
                    stillWaiting.append(sequence)
                }
            }
            // What this update added for the speaker is in `advanced` already, after what was there.
            let added = (advanced.sentUnrefined[speaker.rawValue] ?? []).filter { !waiting.contains($0) }
            advanced.sentUnrefined[speaker.rawValue] = stillWaiting + added
        }
        advanced.sentUnrefined = advanced.sentUnrefined.filter { !$0.value.isEmpty }
        return TranscriptAssembler.turns(from: changed)
    }

    /// Everything said so far, for an agent that starts from nothing (a new session after the old
    /// one was lost). The same block, from `0:00`. Pending segments are left out here too, so that
    /// `update` can deliver them once they settle.
    public static func full(segments: [FilteredSegment], names: SpeakerNames) -> String {
        let turns = TranscriptAssembler.turns(
            from: segments.filter { $0.disposition != .pending && isSendable($0) }
        )
        let end = TranscriptMarkdown.timecode(turns.map(\.end).max() ?? 0)
        return block(turns: turns, range: (from: "0:00", to: end), now: nil, trailer: [], names: sanitised(names))
    }

    // MARK: Private

    private static func isSendable(_ item: FilteredSegment) -> Bool {
        !item.isHidden && !item.segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func block(
        turns: [SpeakerTurn],
        corrections: [SpeakerTurn] = [],
        range: (from: String, to: String)?,
        now: String?,
        trailer: [String],
        names: SpeakerNames
    ) -> String {
        var attributes = range.map { " from=\"\($0.from)\" to=\"\($0.to)\"" } ?? ""
        if let now { attributes += " now=\"\(now)\"" }
        var lines = ["<transcript_update\(attributes)>"]
        for var turn in turns {
            turn.text = MeetingTextTools.escapingAngleBrackets(turn.text)
            lines.append(TranscriptMarkdown.line(for: turn, names: names))
        }
        for var turn in corrections {
            turn.text = MeetingTextTools.escapingAngleBrackets(turn.text)
            lines.append(TranscriptMarkdown.line(for: turn, names: names, note: correctionNote))
        }
        lines.append(contentsOf: trailer)
        lines.append("</transcript_update>")
        return lines.joined(separator: "\n")
    }

    /// Names come from the calendar, so they get the same treatment as the words they introduce.
    private static func sanitised(_ names: SpeakerNames) -> SpeakerNames {
        SpeakerNames(
            me: MeetingTextTools.escapingAngleBrackets(MeetingTextTools.singleLine(names.me)),
            them: MeetingTextTools.escapingAngleBrackets(MeetingTextTools.singleLine(names.them))
        )
    }
}
