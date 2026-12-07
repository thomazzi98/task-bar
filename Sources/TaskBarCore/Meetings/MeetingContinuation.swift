import Foundation

/// Carrying a meeting on in a new one: the title it gets, what is copied from the earlier folder,
/// and what the assistant is told about it.
///
/// The earlier meeting is never touched. The new one gets copies of its summary and transcript in
/// `context/`, where the assistant can read them like any other attached file, and records the link
/// in its own document. "Continued in" on the earlier meeting is found by looking for that link in
/// the others, so nothing is ever written into the old folder.
public enum MeetingContinuation {
    public static let previousSummary = "context/previous-summary.md"
    public static let previousTranscript = "context/previous-transcript.md"
    /// The summary of the meeting before the previous one, when that one was a continuation too.
    public static let earlierSummary = "context/earlier-summary.md"

    /// A file to copy: where it is in the earlier folder and what it is called in the new one.
    public struct Copy: Equatable, Sendable {
        public var source: String
        public var destination: String

        public init(source: String, destination: String) {
            self.source = source
            self.destination = destination
        }
    }

    // MARK: Title

    /// `Weekly sync` becomes `Weekly sync (continued)`, and that one `Weekly sync (continued 2)`, so
    /// a chain of meetings does not pile suffixes up.
    public static func title(continuing previous: String) -> String {
        let trimmed = previous.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Untitled meeting (continued)" }
        if let match = trimmed.wholeMatch(of: /(?<base>.*?)\s*\(continued(?: (?<count>\d{1,3}))?\)/),
           !match.base.isEmpty {
            let next = (match.count.flatMap { Int($0) } ?? 1) + 1
            return "\(match.base) (continued \(next))"
        }
        return "\(trimmed) (continued)"
    }

    // MARK: Files

    /// What to copy from the earlier meeting's folder. The summary and the transcript come along
    /// when they exist. When the earlier meeting itself continued another, its own copy of that
    /// one's summary is carried forward as `earlier-summary.md`; transcripts are never chained
    /// further than one meeting back, so a long series does not grow without limit.
    public static func copies(hasSummary: Bool, hasTranscript: Bool, hasEarlierSummary: Bool) -> [Copy] {
        var copies: [Copy] = []
        if hasSummary { copies.append(Copy(source: "summary.md", destination: previousSummary)) }
        if hasTranscript { copies.append(Copy(source: "transcript.md", destination: previousTranscript)) }
        if hasEarlierSummary { copies.append(Copy(source: previousSummary, destination: earlierSummary)) }
        return copies
    }

    /// The link a new meeting records to the one it continues.
    public static func reference(to meeting: Meeting, folderName: String) -> MeetingReference {
        MeetingReference(id: meeting.id, title: meeting.displayTitle, startedAt: meeting.startedAt, folderName: folderName)
    }

    // MARK: What the assistant is told

    /// The earlier meeting as the opening message presents it, from what is in the new meeting's
    /// `context/`. Nil when the meeting continues nothing.
    public static func previousMeeting(for meeting: Meeting, folder: MeetingFolder) -> MeetingContext.PreviousMeeting? {
        guard let reference = meeting.continuesFrom else { return nil }
        let fileManager = FileManager.default
        func exists(_ path: String) -> Bool { fileManager.fileExists(atPath: folder.resolve(relativePath: path).path) }

        let document = try? String(contentsOf: folder.resolve(relativePath: previousSummary), encoding: .utf8)
        return MeetingContext.PreviousMeeting(
            title: reference.title,
            startedAt: reference.startedAt,
            summary: document.map(summaryBody(inDocument:)),
            transcriptPath: exists(previousTranscript) ? previousTranscript : nil,
            earlierSummaryPath: exists(earlierSummary) ? earlierSummary : nil
        )
    }

    /// The summary without the title and the date line that `summary.md` opens with, which the
    /// element already carries. From the first `##` heading when there is one.
    public static func summaryBody(inDocument document: String) -> String {
        let lines = document.components(separatedBy: .newlines)
        if let first = lines.firstIndex(where: { $0.hasPrefix("## ") }) {
            return lines[first...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let body = lines.drop { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || trimmed.hasPrefix("# ") || (trimmed.hasPrefix("_") && trimmed.hasSuffix("_"))
        }
        return body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Scanning

    /// The meetings that continue `id`, newest first.
    public static func continuations(of id: UUID, in meetings: [Meeting]) -> [Meeting] {
        meetings
            .filter { $0.continuesFrom?.id == id }
            .sorted { $0.startedAt > $1.startedAt }
    }
}
