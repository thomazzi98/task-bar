import Foundation
import Testing
@testable import TaskBarCore

@Suite("A screen recording that finishes after its meeting was saved")
struct MeetingLateRecordingTests {
    private let zone = TimeZone(secondsFromGMT: 0) ?? .current

    /// A saved meeting with a journal that ended, a transcript made from it, and a summary already written.
    private func savedMeeting(in directory: TemporaryDirectory, withJournal: Bool = true) throws -> (MeetingStore, MeetingFolder, Meeting) {
        let store = MeetingStore(root: directory.url.appendingPathComponent("Meetings", isDirectory: true))
        var meeting = Meeting(title: "Design review", createdAt: referenceDate, startedAt: referenceDate, state: .summarizing)
        meeting.otherPartyName = "Ana"
        meeting.summary = MeetingSummaryInfo(generatedAt: referenceDate, preview: "A summary")
        let folder = try store.createMeeting(meeting)
        try store.save(meeting, in: folder)
        if withJournal {
            let writer = try MeetingJournalWriter(url: folder.journalFile)
            try writer.append(.started(MeetingJournalHeader(id: meeting.id, startedAt: referenceDate, languages: [.me: .englishUS, .them: .englishUS])))
            try writer.append(.segment(TranscriptSegment(speaker: .them, sequence: 0, start: 2, end: 6, text: "Can you send the spec?")))
            try writer.append(.segment(TranscriptSegment(speaker: .me, sequence: 0, start: 80, end: 84, text: "Yes, today.")))
            try writer.append(.ended(at: 120, reason: "stopped"))
            writer.synchronize()
            writer.close()
            try MeetingFolderWriter.write(
                MeetingRename.transcript(folder: folder, meeting: meeting, otherParty: "Ana", timeZone: zone) ?? "", to: folder.transcriptFile
            )
        }
        return (store, folder, meeting)
    }

    private func entry(
        _ name: String = "2026-11-28 1430 Safari.mp4", offset: Double? = 10, duration: Double = 100,
        pauses: [RecordedPause] = [], startedAt: Date = referenceDate
    ) -> MeetingScreenRecording {
        MeetingScreenRecording(
            file: "recordings/\(name)", subject: "Safari", startedAt: startedAt, durationSeconds: duration, bytes: 1_000,
            microphone: .recorded, systemAudio: .nothingArrived, endNote: "The window was closed.", offsetSeconds: offset, pauses: pauses
        )
    }

    private func transcript(of folder: MeetingFolder) throws -> String {
        try String(contentsOf: folder.transcriptFile, encoding: .utf8)
    }

    @Test func theEntryIsInTheSavedDocumentWithEverythingTheLiveOneWouldHaveHad() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, _) = try savedMeeting(in: directory)
        let late = entry(pauses: [RecordedPause(start: 20, end: 30)])

        let outcome = try MeetingLateRecording.add(late, to: folder, in: store, timeZone: zone)

        #expect(outcome == .added(transcriptMarked: true))
        let saved = try #require(store.load(folder))
        #expect(saved.screenRecordings == [late], "offset, pauses, the sounds and the note are all kept")
        #expect(saved.screenRecordings.first?.timeline != nil, "so a transcript line can open the video")
    }

    @Test func whatTheMeetingAlreadyHadIsKeptAsItWas() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, before) = try savedMeeting(in: directory)

        try MeetingLateRecording.add(entry(), to: folder, in: store, timeZone: zone)

        var expected = before
        expected.screenRecordings = [entry()]
        #expect(store.load(folder) == expected, "the summary, its state and the other side's name are not touched")
    }

    @Test func theTranscriptSaysWhereTheVideoBeginsAndWhereItStopsAndGoesOn() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, _) = try savedMeeting(in: directory)

        try MeetingLateRecording.add(entry(pauses: [RecordedPause(start: 20, end: 30)]), to: folder, in: store, timeZone: zone)

        let text = try transcript(of: folder)
        let lines = text.split(separator: "\n").map(String.init)
        let marked = lines.filter { $0.contains("Screen recording") }
        #expect(marked.count == 3)
        #expect(marked.first?.hasPrefix("_[0:10] Screen recording: recordings/2026-11-28 1430 Safari.mp4, 1:40") == true)
        #expect(lines.contains("_[0:30] \(MeetingScreenRecording.pausedNote)_"))
        #expect(lines.contains("_[0:40] \(MeetingScreenRecording.resumedNote)_"))
        // The words are where they were, around the new lines, in time order.
        let spec = try #require(lines.firstIndex { $0.contains("Can you send the spec?") })
        let begins = try #require(lines.firstIndex { $0.contains("Screen recording: recordings") })
        let yes = try #require(lines.firstIndex { $0.contains("Yes, today.") })
        #expect(spec < begins && begins < yes)
    }

    @Test func theLinesAreInTheJournalSoAnyLaterTranscriptKeepsThem() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, _) = try savedMeeting(in: directory)
        try MeetingLateRecording.add(entry(pauses: [RecordedPause(start: 20, end: 30)]), to: folder, in: store, timeZone: zone)

        let journal = try MeetingJournalReader.read(at: folder.journalFile)
        #expect(journal.markers.map(\.at) == [10, 30, 40])
        #expect(journal.end == MeetingJournal.End(at: 120, reason: "stopped"), "the journal still ends where it did")
        #expect(journal.segments.count == 2)

        _ = try MeetingRename.renameOtherParty(to: "Marina", folder: folder, store: store, timeZone: zone)
        let renamed = try transcript(of: folder)
        #expect(renamed.contains("Marina"))
        #expect(renamed.contains("Screen recording: recordings/2026-11-28 1430 Safari.mp4"))
        #expect(renamed.contains(MeetingScreenRecording.pausedNote))
    }

    @Test func theTranscriptIsWhatTheRecorderWouldHaveWrittenHadTheRecordingFinishedInTime() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, meeting) = try savedMeeting(in: directory)
        let late = entry(pauses: [RecordedPause(start: 20, end: 30)])
        try MeetingLateRecording.add(late, to: folder, in: store, timeZone: zone)

        // In time, the markers go through the recorder's journal and the same renderer.
        let journal = try MeetingJournalReader.read(at: folder.journalFile)
        let turns = TranscriptAssembler.turns(from: EchoFilter().apply(to: journal.segments, themFinalizedThrough: nil))
        let direct = TranscriptMarkdown.document(
            title: meeting.title, startedAt: meeting.startedAt, timeZone: zone, turns: turns, markers: late.transcriptMarkers,
            names: SpeakerNames(me: "Me", them: "Ana")
        )
        #expect(try transcript(of: folder) == direct)
    }

    @Test func aRecordingAddedTwiceIsAddedOnce() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, _) = try savedMeeting(in: directory)
        try MeetingLateRecording.add(entry(), to: folder, in: store, timeZone: zone)
        let once = try transcript(of: folder)
        let journalOnce = try Data(contentsOf: folder.journalFile)

        let again = try MeetingLateRecording.add(entry(), to: folder, in: store, timeZone: zone)

        #expect(again == .alreadyThere)
        #expect(store.load(folder)?.screenRecordings.count == 1)
        #expect(try transcript(of: folder) == once)
        #expect(try Data(contentsOf: folder.journalFile) == journalOnce, "no second set of lines")
    }

    @Test func aRecordingWhoseStartIsNotKnownIsRecordedAndLeavesTheTranscriptAlone() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, _) = try savedMeeting(in: directory)
        let before = try transcript(of: folder)

        let outcome = try MeetingLateRecording.add(entry(offset: nil), to: folder, in: store, timeZone: zone)

        #expect(outcome == .added(transcriptMarked: false))
        #expect(store.load(folder)?.screenRecordings.count == 1)
        #expect(try transcript(of: folder) == before, "there is no moment on the transcript to put a line at")
    }

    @Test func aMeetingWithNoJournalGetsTheEntryAndKeepsItsTranscriptFile() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, _) = try savedMeeting(in: directory, withJournal: false)
        try MeetingFolderWriter.write("# Old\n\nHand written.\n", to: folder.transcriptFile)

        let outcome = try MeetingLateRecording.add(entry(), to: folder, in: store, timeZone: zone)

        #expect(outcome == .added(transcriptMarked: false))
        #expect(store.load(folder)?.screenRecordings.count == 1)
        #expect(try transcript(of: folder) == "# Old\n\nHand written.\n", "a transcript that cannot be made again is left as it is")
        #expect(!FileManager.default.fileExists(atPath: folder.journalFile.path), "and no journal is made up for it")
    }

    @Test func recordingsStayOldestFirst() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, before) = try savedMeeting(in: directory)
        var meeting = before
        let first = entry("2026-11-28 1430 A.mp4", offset: 5, startedAt: referenceDate)
        let third = entry("2026-11-28 1530 C.mp4", offset: 80, startedAt: referenceDate.addingTimeInterval(3_600))
        meeting.screenRecordings = [first, third]
        try store.save(meeting, in: folder)

        let second = entry("2026-11-28 1500 B.mp4", offset: 40, startedAt: referenceDate.addingTimeInterval(1_800))
        try MeetingLateRecording.add(second, to: folder, in: store, timeZone: zone)

        #expect(store.load(folder)?.screenRecordings.map(\.file) == [first.file, second.file, third.file])
    }

    @Test func aMeetingThatIsGoneIsNotBroughtBack() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, _) = try savedMeeting(in: directory)
        try FileManager.default.removeItem(at: folder.url)

        #expect(throws: (any Error).self) { try MeetingLateRecording.add(entry(), to: folder, in: store, timeZone: zone) }
        #expect(!FileManager.default.fileExists(atPath: folder.url.path), "a late write must not recreate a deleted meeting")
    }

    @Test func aRecordingThatBelongsToTheListedMeetingShowsItsTimelineWhenTheDetailIsLoaded() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let (store, folder, _) = try savedMeeting(in: directory)
        try FileManager.default.createDirectory(at: folder.recordingsDirectory, withIntermediateDirectories: true)
        let file = folder.recordingsDirectory.appendingPathComponent("2026-11-28 1430 Safari.mp4")
        try Data(count: 64).write(to: file)

        try MeetingLateRecording.add(entry(pauses: [RecordedPause(start: 20, end: 30)]), to: folder, in: store, timeZone: zone)

        let meeting = try #require(store.load(folder))
        let detail = MeetingDetail.load(folder: folder, meeting: meeting)
        let item = try #require(detail.screenRecordings.first)
        #expect(item.timeline != nil)
        #expect(item.pauses == [RecordedPause(start: 20, end: 30)])
        #expect(item.microphone == .recorded)
        #expect(item.endNote == "The window was closed.")
    }
}
