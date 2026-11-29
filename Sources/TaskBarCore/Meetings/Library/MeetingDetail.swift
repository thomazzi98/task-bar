import Foundation

/// Everything the detail screen of a saved meeting shows, read from the meeting's folder.
///
/// The screen is a view of the files: `summary.md` for the summary and its action items, the
/// journal for the transcript (passed through the echo filter again, as the summary was written
/// from it) and `assistant.md` for the questions asked. Nothing here needs a running session.
public struct MeetingDetail: Sendable, Equatable {
    /// The whole of `summary.md`, title and date line included, for copying. Nil when none was written.
    public var summaryDocument: String?
    /// The summary as the screen renders it: without the title and date the header already shows, and
    /// without a first "Summary" heading that only repeats the name of the segment it is in.
    public var summary: String?
    public var actionItems: [MeetingActionItem]
    public var turns: [SpeakerTurn]
    public var names: SpeakerNames
    /// What was asked during the meeting, from `assistant.md`.
    public var answers: [MeetingQAItem]
    /// The screen recordings made during the meeting, oldest first: what its document records and
    /// any other finished file in its `recordings/` folder.
    public var screenRecordings: [ScreenRecordingItem]

    public init(
        summaryDocument: String? = nil,
        actionItems: [MeetingActionItem] = [],
        turns: [SpeakerTurn] = [],
        names: SpeakerNames = SpeakerNames(),
        answers: [MeetingQAItem] = [],
        screenRecordings: [ScreenRecordingItem] = []
    ) {
        self.summaryDocument = summaryDocument
        summary = summaryDocument.map {
            MeetingSummaryParser.droppingLeadingSummaryHeading(from: MeetingSummaryParser.body(ofDocument: $0))
        }
        self.actionItems = actionItems
        self.turns = turns
        self.names = names
        self.answers = answers
        self.screenRecordings = screenRecordings
    }

    /// Reads the folder. Blocking file reads, so callers run it off the main thread. Every part
    /// that cannot be read is left empty: a meeting with a damaged file still opens.
    public static func load(folder: MeetingFolder, meeting: Meeting) -> MeetingDetail {
        let summaryDocument = readText(at: folder.summaryFile)
        let items = summaryDocument.map { MeetingSummaryParser.actionItems(in: MeetingSummaryParser.body(ofDocument: $0)) } ?? []
        let party = meeting.otherPartyName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let names = SpeakerNames(me: "Me", them: party.isEmpty ? "Them" : party)
        let answers = readText(at: folder.assistantFile).map(MeetingAssistantLog.parse) ?? []

        var turns: [SpeakerTurn] = []
        if let journal = try? MeetingJournalReader.read(at: folder.journalFile) {
            turns = TranscriptAssembler.turns(from: EchoFilter().apply(to: journal.segments, themFinalizedThrough: nil))
        }
        // Oldest first, the order they were made in, where the list of every recording is newest first.
        let recordings = Array(ScreenRecordingLibrary.recordings(of: meeting, in: folder).reversed())
        return MeetingDetail(
            summaryDocument: summaryDocument, actionItems: items, turns: turns, names: names, answers: answers,
            screenRecordings: recordings
        )
    }

    private static func readText(at url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }
}

extension MeetingSummaryParser {
    /// The text of a `summary.md` document without its title heading and the date line under it.
    ///
    /// With `keepingDate` the date line stays, which is what a note made from the summary wants:
    /// its own title replaces the heading, but the date is still worth having.
    public static func body(ofDocument document: String, keepingDate: Bool = false) -> String {
        var lines = document.components(separatedBy: "\n")[...]
        func dropBlankLines() {
            while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines = lines.dropFirst() }
        }

        dropBlankLines()
        if let first = lines.first, first.hasPrefix("# ") {
            lines = lines.dropFirst()
            dropBlankLines()
            if !keepingDate, let date = lines.first, isDateLine(date) {
                lines = lines.dropFirst()
                dropBlankLines()
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `_2026-11-27 14:30_`, as `document(title:startedAt:timeZone:body:)` writes it.
    private static func isDateLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        // The digit rules out an italic first line the summary's own writer put there.
        return trimmed.count > 2 && trimmed.hasPrefix("_") && trimmed.hasSuffix("_") && trimmed.dropFirst().first?.isNumber == true
    }
}
