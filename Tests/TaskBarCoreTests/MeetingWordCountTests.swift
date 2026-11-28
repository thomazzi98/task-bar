import Foundation
import Testing
@testable import TaskBarCore

@Suite("Counting the words of a meeting")
struct MeetingWordCountTests {
    private let question = "so what do you think about the new pricing plan"

    private func store(in directory: TemporaryDirectory) -> MeetingStore {
        MeetingStore(root: directory.url.appendingPathComponent("Meetings", isDirectory: true))
    }

    /// A journal where the other side asks a question and the microphone hears the speakers say
    /// it again 0.4 s later, which the echo filter hides.
    private func writeJournalWithAnEcho(for meeting: Meeting, in folder: MeetingFolder, ended: Bool = false) throws {
        let writer = try MeetingJournalWriter(url: folder.journalFile)
        try writer.append(.started(MeetingJournalHeader(id: meeting.id, startedAt: referenceDate, languages: [.me: .englishUS, .them: .englishUS])))
        try writer.append(.segment(MeetingFixture.them(0, 10, 14, question)))
        try writer.append(.segment(MeetingFixture.me(0, 10.4, 14.4, question)))
        if ended { try writer.append(.ended(at: 20, reason: "stopped")) }
        writer.synchronize()
        writer.close()
    }

    @Test func aSegmentCountsTheWordsTheRecogniserTimedOrElseTheTextSplitOnWhitespace() {
        #expect(MeetingFixture.them(0, 0, 4, "one two three four").wordCount == 4)
        #expect(MeetingFixture.them(0, 0, 4, "one two  three\nfour five", timed: false).wordCount == 5)
        #expect(MeetingFixture.them(0, 0, 4, "", timed: false).wordCount == 0)
    }

    @Test func aSegmentTheEchoFilterHidIsNotCounted() {
        let filtered = EchoFilter().apply(
            to: [MeetingFixture.them(0, 10, 14, question), MeetingFixture.me(0, 10.4, 14.4, question)],
            themFinalizedThrough: nil
        )
        #expect(filtered.contains { $0.isHidden })

        let stats = MeetingTranscriptStats(visibleIn: filtered, durationSeconds: 14.4)
        #expect(stats.segments == 1)
        #expect(stats.words == 10)
        #expect(stats.durationSeconds == 14.4)
    }

    @Test func aJournalCountsWhatTheRecordingWouldHaveCounted() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let store = store(in: directory)
        let meeting = Meeting(title: "Echo", startedAt: referenceDate, state: .recording)
        let folder = try store.createMeeting(meeting)
        try store.save(meeting, in: folder)
        try writeJournalWithAnEcho(for: meeting, in: folder)

        let journal = try MeetingJournalReader.read(at: folder.journalFile)
        let fromTheJournal = MeetingTranscriptStats(journal: journal)
        let fromTheRecorder = MeetingTranscriptStats(
            visibleIn: EchoFilter().apply(to: journal.segments, themFinalizedThrough: nil), durationSeconds: journal.duration
        )
        #expect(fromTheJournal == fromTheRecorder)
        // The echo of the question is not ten more words said by the person.
        #expect(fromTheJournal.words == 10)
        #expect(fromTheJournal.segments == 1)
    }

    @Test func aRecoveredMeetingDoesNotCountTheEchoAsWords() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let store = store(in: directory)
        let meeting = Meeting(title: "Crashed", startedAt: referenceDate, state: .recording)
        let folder = try store.createMeeting(meeting)
        try store.save(meeting, in: folder)
        try writeJournalWithAnEcho(for: meeting, in: folder)

        let recovered = store.recoverInterrupted(meeting, in: folder)
        #expect(recovered.transcript.words == 10)
        #expect(recovered.transcript.segments == 1)
    }

    @Test func aRebuiltMeetingDoesNotCountTheEchoAsWords() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let store = store(in: directory)
        let meeting = Meeting(title: "Lost document", startedAt: referenceDate, state: .recording)
        let folder = try store.createMeeting(meeting)
        try writeJournalWithAnEcho(for: meeting, in: folder, ended: true)

        let rebuilt = store.rebuild(folder)
        #expect(rebuilt.transcript.words == 10)
        #expect(rebuilt.transcript.segments == 1)
    }

    @Test func aJournalWithNothingInItCountsNothing() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let store = store(in: directory)
        let meeting = Meeting(title: "Silent", startedAt: referenceDate, state: .recording)
        let folder = try store.createMeeting(meeting)
        try store.save(meeting, in: folder)
        let writer = try MeetingJournalWriter(url: folder.journalFile)
        try writer.append(.started(MeetingJournalHeader(id: meeting.id, startedAt: referenceDate, languages: [.me: .englishUS])))
        writer.synchronize()
        writer.close()

        let recovered = store.recoverInterrupted(meeting, in: folder)
        #expect(recovered.transcript.words == 0)
        #expect(recovered.transcript.segments == 0)
    }
}
