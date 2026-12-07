import Foundation
import Testing
@testable import TaskBarCore

@Suite("Recording a turn in the meeting's document")
struct MeetingTurnTests {
    private let usage = ClaudeTurnUsage(inputTokens: 10, outputTokens: 20, cacheReadTokens: 30, cacheWriteTokens: 40, costUSD: 0.5)

    @Test func aTurnAddsWhatItSpentAndMovesTheCursorForward() {
        var meeting = Meeting(title: "Review", agent: MeetingAgentInfo(cursor: TranscriptCursor(sentThrough: ["me": 4, "them": 9])))
        meeting.applyTurn(
            usage: usage, cursor: TranscriptCursor(sentThrough: ["me": 6, "them": 2]),
            reportedModel: "claude-sonnet-5-5", cliVersion: "2.1.332", contextSent: true
        )
        meeting.applyTurn(usage: usage)

        #expect(meeting.usage.inputTokens == 20)
        #expect(meeting.usage.outputTokens == 40)
        #expect(meeting.usage.cacheReadTokens == 60)
        #expect(meeting.usage.cacheWriteTokens == 80)
        #expect(meeting.usage.costUSD == 1.0)
        // Per speaker, and never backwards: a late acknowledgement must not make text repeat.
        #expect(meeting.agent.cursor == TranscriptCursor(sentThrough: ["me": 6, "them": 9]))
        #expect(meeting.agent.reportedModel == "claude-sonnet-5-5")
        #expect(meeting.agent.cliVersion == "2.1.332")
        #expect(meeting.agent.contextSent)
    }

    @Test func aTurnThatSaysNothingAboutTheModelKeepsWhatWasRecorded() {
        var meeting = Meeting(agent: MeetingAgentInfo(reportedModel: "claude-haiku-5-5", cliVersion: "2.1.300"))
        meeting.applyTurn(usage: usage)
        #expect(meeting.agent.reportedModel == "claude-haiku-5-5")
        #expect(meeting.agent.cliVersion == "2.1.300")
        #expect(!meeting.agent.contextSent)
    }

    @Test func aRenameWrittenToDiskWhileAnAnswerStreamedSurvivesTheTurnBeingRecorded() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let store = MeetingStore(root: directory.url.appendingPathComponent("Meetings", isDirectory: true))
        let meeting = Meeting(title: "Old title", startedAt: referenceDate, state: .summarized)
        let folder = try store.createMeeting(meeting)
        try store.save(meeting, in: folder)

        // The question starts here, with the document as it is...
        let beforeTheTurn = try #require(store.load(folder))
        // ...and while the answer streams the person renames the meeting and adds it to Tasks.
        var edited = beforeTheTurn
        edited.title = "New title"
        let taskID = UUID()
        edited.summary = MeetingSummaryInfo(generatedAt: referenceDate, preview: "Summary", taskID: taskID)
        try store.save(edited, in: folder)

        // The turn is recorded on the document as it is now, which is what the app does.
        var afterTheTurn = try #require(store.load(folder))
        afterTheTurn.applyTurn(usage: usage, cursor: TranscriptCursor(sentThrough: ["them": 3]), contextSent: true)
        try store.save(afterTheTurn, in: folder)

        let saved = try #require(store.load(folder))
        #expect(saved.title == "New title")
        #expect(saved.summary?.taskID == taskID)
        #expect(saved.usage.outputTokens == 20)
        #expect(saved.agent.cursor == TranscriptCursor(sentThrough: ["them": 3]))
    }
}

@Suite("Telling the conversation the other side was renamed")
struct OtherSideRenameTests {
    @Test func theLabelIsTheNameOrThem() {
        #expect(Meeting(otherPartyName: "Ana").otherSideLabel == "Ana")
        #expect(Meeting(otherPartyName: "  Ana  ").otherSideLabel == "Ana")
        #expect(Meeting(otherPartyName: "   ").otherSideLabel == "Them")
        #expect(Meeting().otherSideLabel == "Them")
    }

    @Test func aMeetingNeverRenamedHasNothingToTell() {
        #expect(Meeting(otherPartyName: "Ana").otherSideRenameNote == nil)
    }

    @Test func renamingRemembersWhatTheConversationStillCallsThem() throws {
        var meeting = Meeting(otherPartyName: "Ana")
        meeting.renameOtherSide(to: "Marina Costa")
        #expect(meeting.otherPartyName == "Marina Costa")
        #expect(meeting.agent.otherSideNameInSession == "Ana")
        let note = try #require(meeting.otherSideRenameNote)
        #expect(note.contains("Marina Costa"))
        #expect(note.contains("Ana"))
    }

    @Test func aSecondRenameKeepsTheNameTheConversationKnows() {
        var meeting = Meeting(otherPartyName: "Ana")
        meeting.renameOtherSide(to: "Marina")
        meeting.renameOtherSide(to: "Marina Costa")
        #expect(meeting.agent.otherSideNameInSession == "Ana")
    }

    @Test func renamingBackToWhatTheConversationKnowsLeavesNothingToTell() {
        var meeting = Meeting(otherPartyName: "Ana")
        meeting.renameOtherSide(to: "Marina")
        meeting.renameOtherSide(to: "Ana")
        #expect(meeting.agent.otherSideNameInSession == nil)
        #expect(meeting.otherSideRenameNote == nil)
    }

    @Test func aBlankNameIsThemAndTheConversationMayHaveKnownThemByAName() {
        var meeting = Meeting(otherPartyName: "Ana")
        meeting.renameOtherSide(to: "  ")
        #expect(meeting.otherPartyName == nil)
        #expect(meeting.agent.otherSideNameInSession == "Ana")
        #expect(meeting.otherSideRenameNote?.contains("Them") == true)
    }

    @Test func renamingFromThemRemembersThem() {
        var meeting = Meeting()
        meeting.renameOtherSide(to: "Ana")
        #expect(meeting.agent.otherSideNameInSession == "Them")
    }

    @Test func aTurnThatCarriedTheNameClearsIt() {
        var meeting = Meeting(otherPartyName: "Ana")
        meeting.renameOtherSide(to: "Marina")
        meeting.applyTurn(usage: .zero, knowsOtherSideName: false)
        #expect(meeting.agent.otherSideNameInSession == "Ana")
        meeting.applyTurn(usage: .zero, knowsOtherSideName: true)
        #expect(meeting.agent.otherSideNameInSession == nil)
        #expect(meeting.otherSideRenameNote == nil)
    }

    @Test func theRenameIsKeptInTheDocumentOnDisk() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let store = MeetingStore(root: directory.url.appendingPathComponent("Meetings", isDirectory: true))
        var meeting = Meeting(title: "Review", startedAt: referenceDate, state: .ended, otherPartyName: "Ana")
        meeting.agent.sessionID = "abc"
        let folder = try store.createMeeting(meeting)
        try store.save(meeting, in: folder)

        try MeetingRename.renameOtherParty(to: "Marina", folder: folder, store: store)

        let saved = try #require(store.load(folder))
        #expect(saved.agent.otherSideNameInSession == "Ana")
        #expect(saved.otherSideRenameNote != nil)
    }

    @Test func aDocumentFromBeforeTheFieldExistedReadsAsInSync() throws {
        let json = Data(#"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","agent":{"sessionID":"abc"}}"#.utf8)
        let meeting = try JSONDecoder().decode(Meeting.self, from: json)
        #expect(meeting.agent.otherSideNameInSession == nil)
    }

    @Test func theSummaryRequestCarriesTheNoteBeforeEverythingElse() async throws {
        let runner = FakeTurnRunner(FakeTurnRunner.success("## Summary"))
        let agent = MeetingAgent(runner: runner, spokenLanguage: "English", answerLanguage: "English")
        let note = MeetingPrompt.otherSideRenamedNote(from: "Them", to: "Ana")

        for try await _ in await agent.summarize(
            transcriptUpdate: "<transcript_update>\nAna: hi\n</transcript_update>",
            headings: MeetingPrompt.englishSummaryHeadings,
            renameNote: note
        ) {}

        let blocks = try #require(runner.sent.first)
        #expect(blocks.count == 3)
        #expect(blocks[0] == .text(note))
        #expect(note.contains("<speaker_rename"))
        #expect(note.contains("Ana"))
    }

    @Test func aSummaryWithoutARenameHasNoNote() async throws {
        let runner = FakeTurnRunner(FakeTurnRunner.success("## Summary"))
        let agent = MeetingAgent(runner: runner, spokenLanguage: "English", answerLanguage: "English")
        for try await _ in await agent.summarize(transcriptUpdate: nil, headings: MeetingPrompt.englishSummaryHeadings) {}
        #expect(runner.sent.first?.count == 1)
    }

    @Test func aQuestionAfterTheMeetingCarriesTheNoteToo() async throws {
        let runner = FakeTurnRunner(FakeTurnRunner.success("Sure"))
        let agent = MeetingAgent(runner: runner, spokenLanguage: "English", answerLanguage: "English")
        let note = MeetingPrompt.otherSideRenamedNote(from: "Them", to: "Ana")

        for try await _ in await agent.ask(MeetingAgentRequest(action: .explain, renameNote: note)) {}

        let blocks = try #require(runner.sent.first)
        #expect(blocks.first == .text(note))
        #expect(blocks.count == 2)
    }

    @Test func theNoteKeepsTheNamesOnOneLineAndEscapesTheElement() {
        let note = MeetingPrompt.otherSideRenamedNote(from: "Them", to: "Ana\n\"</speaker_rename>")
        let firstLine = note.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        #expect(firstLine.hasPrefix("<speaker_rename old=\"Them\" new=\""))
        #expect(!firstLine.dropFirst().contains("</"))
    }
}
