import Foundation

extension MeetingStore {
    /// A meeting that was recording when the app stopped, as the history should have it: marked
    /// interrupted, with the length and the words that the journal holds. `meeting.json` of a
    /// recording has no such figures yet (they are written when it ends), and without them the
    /// meeting would read as one where nothing was said, with no way to summarise it.
    public func recoverInterrupted(_ meeting: Meeting, in folder: MeetingFolder) -> Meeting {
        var recovered = meeting
        recovered.state = .interrupted
        if let journal = try? MeetingJournalReader.read(at: folder.journalFile) {
            recovered.transcript = MeetingTranscriptStats(journal: journal)
            recovered.endedAt = meeting.endedAt ?? meeting.startedAt.addingTimeInterval(journal.duration)
        }
        try? save(recovered, in: folder)
        return recovered
    }

    /// Looks through the meetings folder once for meetings left half way: those that were recording
    /// become interrupted (see `recoverInterrupted`), and those that were being summarised go back
    /// to ended, which is what lets the history offer to summarise them. `working` names the
    /// folders something is working on right now (the meeting being recorded, a summary being
    /// written), which are left alone. Returns the folder names of the meetings that were found
    /// recording, since those are news for the person.
    public func recoverUnfinishedMeetings(except working: Set<String> = []) -> [String] {
        var recovered: [String] = []
        for item in list() where !working.contains(item.folder.name) {
            switch item.meeting.state {
            case .recording:
                _ = recoverInterrupted(item.meeting, in: item.folder)
                recovered.append(item.folder.name)
            case .summarizing:
                var meeting = item.meeting
                meeting.state = .ended
                try? save(meeting, in: item.folder)
            default:
                break
            }
        }
        return recovered
    }
}
