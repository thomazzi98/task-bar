import Foundation

/// Changing what the other side is called in a saved meeting: its document, and `transcript.md`,
/// which carries the name in front of every line they said.
public enum MeetingRename {
    /// `transcript.md` as it reads with `otherParty` as the other side's name, made again from the
    /// journal the same way the recorder makes it. Nil when there is no journal to make it from.
    public static func transcript(
        folder: MeetingFolder,
        meeting: Meeting,
        otherParty: String?,
        timeZone: TimeZone = .current
    ) -> String? {
        guard let journal = try? MeetingJournalReader.read(at: folder.journalFile) else { return nil }
        let name = otherParty?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let turns = TranscriptAssembler.turns(from: EchoFilter().apply(to: journal.segments, themFinalizedThrough: nil))
        return TranscriptMarkdown.document(
            title: meeting.title,
            startedAt: meeting.startedAt,
            timeZone: timeZone,
            turns: turns,
            markers: journal.markers,
            names: SpeakerNames(me: "Me", them: name.isEmpty ? "Them" : name)
        )
    }

    /// Gives the other side a new name: in `meeting.json`, and in `transcript.md`, made again from the
    /// journal. An empty name goes back to "Them". The document also remembers what the Claude
    /// conversation still calls them, so the next summary or question can say. Returns the updated
    /// meeting.
    @discardableResult
    public static func renameOtherParty(
        to name: String,
        folder: MeetingFolder,
        store: MeetingStore,
        timeZone: TimeZone = .current
    ) throws -> Meeting {
        guard var meeting = store.load(folder) else { throw MeetingStoreError.notAMeetingFolder(folder.name) }
        meeting.renameOtherSide(to: name)
        // The transcript first: if it cannot be written, the document still says what the files say.
        if let text = transcript(folder: folder, meeting: meeting, otherParty: meeting.otherPartyName, timeZone: timeZone) {
            try MeetingFolderWriter.write(text, to: folder.transcriptFile)
        }
        try store.save(meeting, in: folder)
        return meeting
    }
}
