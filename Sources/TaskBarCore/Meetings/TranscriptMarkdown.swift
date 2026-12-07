import Foundation

/// Renders a transcript as the plain, greppable Markdown of `transcript.md`.
///
/// The format is deliberately boring, one line per turn with no bold and no blank lines between
/// them, because the reader is usually Claude Code searching it, and the output is deterministic
/// (same input, same bytes) so it can be rewritten freely without churn.
public enum TranscriptMarkdown {
    /// `12:34`, or `1:02:03` from one hour on. Minutes are not padded to two digits below an hour
    /// and the hour never is, so the first second of a meeting reads `0:00`.
    public static func timecode(_ seconds: TimeInterval) -> String {
        let total = seconds.isFinite ? max(Int(seconds.rounded(.down)), 0) : 0
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secondsPart = total % 60
        if hours > 0 {
            return "\(hours):" + twoDigits(minutes) + ":" + twoDigits(secondsPart)
        }
        return "\(minutes):" + twoDigits(secondsPart)
    }

    /// `[12:34] Me: text`. Line breaks inside the text become spaces so a turn is always one line.
    ///
    /// A `note` goes in parentheses after the name, `[12:34] Me (note): text`.
    public static func line(for turn: SpeakerTurn, names: SpeakerNames, note: String? = nil) -> String {
        let name = MeetingTextTools.singleLine(names.name(for: turn.speaker))
        let noted = note.map { " (\($0))" } ?? ""
        return "[\(timecode(turn.start))] \(name)\(noted): \(MeetingTextTools.singleLine(turn.text))"
    }

    /// The whole file: a title, the date, then every turn with the markers (pauses, language
    /// changes...) between them as italic lines, all in time order. Pending turns are included.
    public static func document(
        title: String,
        startedAt: Date,
        timeZone: TimeZone,
        turns: [SpeakerTurn],
        markers: [MeetingMarker],
        names: SpeakerNames
    ) -> String {
        let cleanTitle = MeetingTextTools.singleLine(title)
        var lines = [
            "# " + (cleanTitle.isEmpty ? "Meeting" : cleanTitle),
            "",
            "_" + MeetingTextTools.dateTime(startedAt, in: timeZone) + "_",
            ""
        ]

        // Markers sort before a turn that starts at the same second: a language change belongs to
        // the speech that follows it.
        struct Entry {
            var time: TimeInterval
            var rank: Int
            var index: Int
            var text: String
        }
        var entries: [Entry] = []
        for (index, marker) in markers.enumerated() {
            guard let text = markerText(marker, names: names) else { continue }
            entries.append(Entry(time: marker.at, rank: 0, index: index, text: "_[\(timecode(marker.at))] \(text)_"))
        }
        for (index, turn) in turns.enumerated() {
            entries.append(Entry(time: turn.start, rank: 1, index: index, text: line(for: turn, names: names)))
        }
        entries.sort { ($0.time, $0.rank, $0.index) < ($1.time, $1.rank, $1.index) }

        lines.append(contentsOf: entries.map(\.text))
        return lines.joined(separator: "\n") + "\n"
    }

    /// What a marker says, or nil for one that has nothing readable to say.
    public static func markerText(_ marker: MeetingMarker, names: SpeakerNames) -> String? {
        switch marker.kind {
        case .language:
            guard let language = marker.language else { return nil }
            return "Language changed to \(language.englishName)"
        case .restart:
            guard let speaker = marker.speaker else { return "Audio restarted" }
            return "Audio restarted (\(MeetingTextTools.singleLine(names.name(for: speaker))))"
        case .paused:
            return "Recording paused"
        case .resumed:
            return "Recording resumed"
        case .microphoneMuted:
            return "Microphone muted"
        case .microphoneUnmuted:
            return "Microphone unmuted"
        case .dropped:
            let source = marker.speaker.map { " of \(MeetingTextTools.singleLine(names.name(for: $0))) audio" } ?? " of audio"
            let seconds = Int((marker.seconds ?? 0).rounded())
            return "Lost \(seconds) s" + source
        case .note:
            let text = MeetingTextTools.singleLine(marker.text ?? "")
            return text.isEmpty ? nil : text
        case .unknown:
            return nil
        }
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
