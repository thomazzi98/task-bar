import Foundation

/// Which segments the agent has already been sent: per speaker, the highest sequence delivered.
///
/// Persisted in `meeting.json`, so a resumed meeting continues where the conversation with the
/// model left off instead of resending (and paying for) the whole transcript.
public struct TranscriptCursor: Codable, Sendable, Equatable {
    /// Keyed by `MeetingSpeaker.rawValue`. A missing speaker means nothing was sent for them.
    public var sentThrough: [String: Int]

    public init() {
        sentThrough = [:]
    }

    public init(sentThrough: [String: Int]) {
        self.sentThrough = sentThrough
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sentThrough = (try? container.decodeIfPresent([String: Int].self, forKey: .sentThrough)) ?? [:]
    }

    private enum CodingKeys: String, CodingKey {
        case sentThrough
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
    public static func update(
        segments: [FilteredSegment],
        cursor: TranscriptCursor,
        partials: [MeetingSpeaker: String],
        names: SpeakerNames,
        now: TimeInterval? = nil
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
                if isSendable(item) { fresh.append(item) }
                advanced.sentThrough[speaker.rawValue] = item.segment.sequence
            }
        }

        let safeNames = sanitised(names)
        let turns = TranscriptAssembler.turns(from: fresh)
        let partialLines = [MeetingSpeaker.them, .me].compactMap { speaker -> String? in
            guard let raw = partials[speaker] else { return nil }
            let text = MeetingTextTools.escapingAngleBrackets(MeetingTextTools.singleLine(raw))
            guard !text.isEmpty else { return nil }
            let name = safeNames.name(for: speaker).replacingOccurrences(of: "\"", with: "'")
            return "<partial speaker=\"\(name)\">\(text)</partial>"
        }
        guard !turns.isEmpty || !partialLines.isEmpty || now != nil else { return (nil, advanced) }

        let range = turns.isEmpty ? nil : (
            from: TranscriptMarkdown.timecode(turns.map(\.start).min() ?? 0),
            to: TranscriptMarkdown.timecode(turns.map(\.end).max() ?? 0)
        )
        let text = block(turns: turns, range: range, now: now.map(TranscriptMarkdown.timecode), trailer: partialLines, names: safeNames)
        return (text, advanced)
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
