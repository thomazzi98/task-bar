import Foundation

/// A screen recording that was finished after its meeting was saved.
///
/// A meeting's Stop waits only so long for the recording that belongs to it
/// (`ScreenRecordingLimits.meetingStopWait`): the capture of the meeting does not go on for as long as a
/// file takes to make. A recording still being finished then is not lost, its file is in the meeting's
/// `recordings/` folder, but the meeting's document and transcript were written without it, so it would
/// have no "from" time, no play control on the transcript and no note on what happened to its sounds.
/// This puts it in, the way it would have gone in had it finished in time: its entry in `meeting.json`,
/// and, when the entry says where the video begins, the lines `transcript.md` carries about it.
///
/// `transcript.md` is made from the journal (`segments.jsonl`), which is the meeting's record, so the
/// lines go into the journal as markers and the transcript is made again from it, as it is for a new
/// name for the other side. A later rename therefore keeps them.
public enum MeetingLateRecording {
    public enum Outcome: Equatable, Sendable {
        /// The document has the recording now. `transcriptMarked` says whether `transcript.md` and the
        /// journal learned of it too: not when the entry has no place on the transcript (its start is
        /// not known), and not when the meeting has no journal to make the transcript from.
        case added(transcriptMarked: Bool)
        /// The document already had a recording of that file: nothing was written, so a repeat is harmless.
        case alreadyThere
    }

    /// Adds `entry` to the saved meeting in `folder`.
    ///
    /// The caller must be the only writer of the meeting's document at that moment. The document is read
    /// again here and only the entry is added to it, so what was written since it was last read, a
    /// summary or a new name for the other side, is kept; the entry goes first, because it is the part
    /// that matters, and a transcript that cannot be made again is logged by the caller and not thrown.
    @discardableResult
    public static func add(
        _ entry: MeetingScreenRecording,
        to folder: MeetingFolder,
        in store: MeetingStore,
        timeZone: TimeZone = .current
    ) throws -> Outcome {
        guard var meeting = store.load(folder) else { throw MeetingStoreError.notAMeetingFolder(folder.name) }
        guard !meeting.screenRecordings.contains(where: { $0.file == entry.file }) else { return .alreadyThere }

        // Oldest first, as they are everywhere else. A recording that finishes late is the last one a
        // meeting has made, but the document may have been edited or may hold ones made on other days.
        let index = meeting.screenRecordings.firstIndex { $0.startedAt > entry.startedAt } ?? meeting.screenRecordings.count
        meeting.screenRecordings.insert(entry, at: index)
        try store.save(meeting, in: folder)

        let markers = entry.transcriptMarkers
        guard !markers.isEmpty, FileManager.default.fileExists(atPath: folder.journalFile.path) else {
            return .added(transcriptMarked: false)
        }
        // Appended after the journal's last line, which the reader takes for what it is: a marker. The
        // journal is the record, so what is in it survives the transcript being made again.
        let journal = try MeetingJournalWriter(url: folder.journalFile)
        defer { journal.close() }
        for marker in markers { try journal.append(.marker(marker)) }
        journal.synchronize()

        guard let text = MeetingRename.transcript(
            folder: folder, meeting: meeting, otherParty: meeting.otherPartyName, timeZone: timeZone
        ) else { return .added(transcriptMarked: false) }
        try MeetingFolderWriter.write(text, to: folder.transcriptFile)
        return .added(transcriptMarked: true)
    }
}
