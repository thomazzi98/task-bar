import Foundation

/// The text TaskBar appends to a meeting's own records as the assistant answers: `assistant.md`,
/// which people and Claude Code read, and `.taskbar/turns.jsonl`, which holds the measurements.
public enum MeetingAssistantLog {
    /// What `assistant.md` starts with, written once before the first entry.
    public static let fileHeader = """
    # Assistant

    What was asked during the meeting and what the assistant answered. Times count from the start of the recording.

    """

    /// One finished exchange as a Markdown section: a heading with the time and the action, the
    /// typed question when there was one, then the answer.
    public static func entry(for card: AnswerCard) -> String {
        var lines = ["", "## [\(TranscriptMarkdown.timecode(card.askedAt))] \(card.heading)", ""]
        if let question = card.question.map(MeetingTextTools.singleLine), !question.isEmpty {
            lines.append("> \(question)")
            lines.append("")
        }
        if let screenshot = card.screenshotPath {
            lines.append("_Screenshot: \(screenshot)_")
            lines.append("")
        }
        switch card.state {
        case .failed(let message):
            lines.append("_The assistant could not answer: \(MeetingTextTools.singleLine(message))_")
        case .interrupted:
            lines.append(card.text.trimmingCharacters(in: .whitespacesAndNewlines))
            lines.append("")
            lines.append("_Interrupted._")
        case .thinking, .streaming, .done:
            lines.append(card.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A question asked from the history after the meeting was over: a section like a live one,
    /// headed by the wall-clock time it was asked at, since meeting time stopped with the
    /// recording.
    public static func entry(afterMeetingQuestion question: String, answer: String, askedAt: Date, timeZone: TimeZone) -> String {
        var lines = ["", "## [after the meeting, \(MeetingTextTools.dateTime(askedAt, in: timeZone))] Question", ""]
        let asked = MeetingTextTools.singleLine(question)
        if !asked.isEmpty {
            lines.append("> \(asked)")
            lines.append("")
        }
        lines.append(answer.trimmingCharacters(in: .whitespacesAndNewlines))
        return lines.joined(separator: "\n") + "\n"
    }

    /// Adds `entry` to the meeting's `assistant.md`, which is created, with its header, when it
    /// does not exist yet. The file is only ever appended to, so what Claude Code or the user
    /// added by hand stays.
    public static func append(_ entry: String, to folder: MeetingFolder) throws {
        let url = folder.assistantFile
        let isNew = !FileManager.default.fileExists(atPath: url.path)
        if isNew { try MeetingFolderWriter.write("", to: url) }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(((isNew ? fileHeader : "") + entry).utf8))
    }

    /// One line of `.taskbar/turns.jsonl`: when, what, which model, how long and how many tokens. No text from
    /// the meeting or from the answer goes in, so the file is safe to attach to a bug report.
    public static func turnLine(for card: AnswerCard) -> String {
        var record: [String: Any] = [
            "at": (card.askedAt * 1000).rounded() / 1000,
            "action": card.action.identifier
        ]
        if card.isAutomatic { record["automatic"] = true }
        if let model = card.model { record["model"] = model }
        switch card.state {
        case .done: record["outcome"] = "done"
        case .interrupted: record["outcome"] = "interrupted"
        case .failed(let message):
            record["outcome"] = "failed"
            record["error"] = String(MeetingTextTools.singleLine(message).prefix(200))
        case .thinking, .streaming: record["outcome"] = "unfinished"
        }
        if let latency = card.firstTokenLatency { record["firstToken"] = (latency * 1000).rounded() / 1000 }
        if let duration = card.duration { record["duration"] = (duration * 1000).rounded() / 1000 }
        if let usage = card.usage {
            record["inputTokens"] = usage.inputTokens
            record["outputTokens"] = usage.outputTokens
            record["cacheReadTokens"] = usage.cacheReadTokens
            record["cacheWriteTokens"] = usage.cacheWriteTokens
            if let cost = usage.costUSD { record["costUSD"] = cost }
        }
        let data = (try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// The name of a screenshot file: its number and the meeting time it was taken at, such as
    /// `003-00h41m07.jpg`. Sorts in the order they were taken.
    public static func screenshotFileName(index: Int, offset: TimeInterval) -> String {
        let total = max(Int(offset.rounded(.down)), 0)
        return String(format: "%03d-%02dh%02dm%02d.jpg", max(index, 0), total / 3600, (total % 3600) / 60, total % 60)
    }
}

extension TranscriptCursor {
    /// This cursor moved forward to at least `other`, speaker by speaker. A request that is
    /// acknowledged late (after a newer one already moved the cursor) must never pull it back.
    ///
    /// What is still waiting for a correction follows whichever cursor is further along: it was
    /// worked out from more of the meeting. Where they are level, only what both still wait for does.
    public func advanced(to other: TranscriptCursor) -> TranscriptCursor {
        var merged = sentThrough
        for (speaker, sequence) in other.sentThrough {
            merged[speaker] = max(merged[speaker] ?? -1, sequence)
        }
        var waiting = sentUnrefined
        let speakers = Set(sentThrough.keys).union(other.sentThrough.keys)
            .union(sentUnrefined.keys).union(other.sentUnrefined.keys)
        for speaker in speakers {
            let mine = sentThrough[speaker] ?? -1
            let theirs = other.sentThrough[speaker] ?? -1
            if theirs > mine {
                waiting[speaker] = other.sentUnrefined[speaker]
            } else if theirs == mine {
                let common = Set(other.sentUnrefined[speaker] ?? [])
                waiting[speaker] = (sentUnrefined[speaker] ?? []).filter(common.contains)
            }
        }
        return TranscriptCursor(sentThrough: merged, sentUnrefined: waiting.filter { !$0.value.isEmpty })
    }
}
