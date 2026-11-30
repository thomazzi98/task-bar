import Foundation
import Testing
@testable import TaskBarCore

private let utc = TimeZone(identifier: "UTC") ?? .gmt

private var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    return calendar
}

@Suite("Assistant log parsing")
struct AssistantLogParsingTests {
    private func card(
        _ action: MeetingAction,
        at time: TimeInterval,
        question: String? = nil,
        text: String,
        screenshot: String? = nil
    ) -> AnswerCard {
        var card = AnswerCard(action: action, question: question, askedAt: time, screenshotPath: screenshot)
        card.apply(.finished(text: text, usage: ClaudeTurnUsage(), firstTokenLatency: nil, duration: 1))
        return card
    }

    private func file(_ cards: [AnswerCard]) -> String {
        MeetingAssistantLog.fileHeader + cards.map(MeetingAssistantLog.entry(for:)).joined()
    }

    @Test func readsBackWhatTheSessionWrote() {
        let markdown = file([
            card(.answerLastQuestion, at: 751, text: "**Yes: 24 hours.**\n\n- Per customer.\n- Not global."),
            card(.question("Which customers use keys?"), at: 640, question: "Which customers use keys?", text: "Only the web checkout.")
        ])
        let items = MeetingAssistantLog.parse(markdown)

        #expect(items.count == 2)
        #expect(items[0].title == "Answer")
        #expect(items[0].askedAt == 751)
        #expect(items[0].question == nil)
        #expect(items[0].text == "**Yes: 24 hours.**\n\n- Per customer.\n- Not global.")
        #expect(items[0].state == .done)
        #expect(items[1].title == "Question")
        #expect(items[1].question == "Which customers use keys?")
        #expect(items[1].text == "Only the web checkout.")
    }

    @Test func aScreenshotReferenceBecomesItsOwnField() {
        let markdown = file([
            card(.screenshot(question: "What is this chart?"), at: 2_467, question: "What is this chart?",
                 text: "Revenue by month.", screenshot: "screenshots/001-00h41m07.jpg")
        ])
        let item = MeetingAssistantLog.parse(markdown).first

        #expect(item?.title == "Screen")
        #expect(item?.question == "What is this chart?")
        #expect(item?.screenshotPath == "screenshots/001-00h41m07.jpg")
        #expect(item?.text == "Revenue by month.")
        #expect(item?.askedAt == 2_467)
    }

    @Test func anInterruptedAnswerKeepsItsTextAndItsMark() {
        var interrupted = AnswerCard(action: .recap(minutes: nil), askedAt: 61)
        interrupted.apply(.answer("The team agreed on"))
        interrupted.interrupt()
        let item = MeetingAssistantLog.parse(file([interrupted])).first

        #expect(item?.state == .interrupted)
        #expect(item?.text == "The team agreed on")
    }

    @Test func aFailureIsReadBackAsOne() {
        var failed = AnswerCard(action: .whatToSayNow, askedAt: 90)
        failed.fail("Claude stopped responding.")
        let item = MeetingAssistantLog.parse(file([failed])).first

        #expect(item?.state == .failed("Claude stopped responding."))
        #expect(item?.text == "")
    }

    @Test func aHeadingInsideAnAnswerDoesNotSplitIt() {
        let markdown = file([
            card(.recap(minutes: nil), at: 300, text: "Intro\n\n## Decisions\n\n- Ship it\n\n## [not a time] nope")
        ])
        let items = MeetingAssistantLog.parse(markdown)

        #expect(items.count == 1)
        #expect(items[0].text.contains("## Decisions"))
        #expect(items[0].text.contains("## [not a time] nope"))
    }

    @Test func timesOverAnHourAreRead() {
        let item = MeetingAssistantLog.parse(file([card(.explain, at: 3_725, text: "It is a retry key.")])).first
        #expect(item?.askedAt == 3_725)
    }

    @Test func aFileWithNoEntriesGivesNothing() {
        #expect(MeetingAssistantLog.parse("").isEmpty)
        #expect(MeetingAssistantLog.parse(MeetingAssistantLog.fileHeader).isEmpty)
        #expect(MeetingAssistantLog.parse("just some words\nwithout a heading").isEmpty)
    }

    @Test func readsTheFileTheRealEngineWrote() {
        // Verbatim from a `--meeting-simulate` run: the model's bullets are "•", not "-".
        let markdown = """
        # Assistant

        What was asked during the meeting and what the assistant answered. Times count from the start of the recording.

        ## [0:16] Answer

        **Yes, the item potency key is scoped per customer.**

        • They're confirming the scope of the key in the retry policy design
        • This establishes a baseline before discussing further details about charges

        ## [0:25] Question

        > Who owes what after this call

        **You will update the document.**

        • The other person asked who would update it; you committed to doing it
        • No timeline specified yet—may want to confirm when

        """
        let items = MeetingAssistantLog.parse(markdown)

        #expect(items.map(\.title) == ["Answer", "Question"])
        #expect(items.map(\.askedAt) == [16, 25])
        #expect(items[0].question == nil)
        #expect(items[1].question == "Who owes what after this call")
        #expect(items[0].text.hasPrefix("**Yes, the item potency key is scoped per customer.**"))
        #expect(items[0].text.hasSuffix("further details about charges"))
        #expect(items[1].text.hasSuffix("may want to confirm when"))
        #expect(items.allSatisfy { $0.state == .done })
    }

    @Test func aLiveCardConvertsWithItsTime() {
        let live = card(.whatToSayNow, at: 512, text: "Ask about refunds.")
        let item = MeetingQAItem(card: live)

        #expect(item.title == "Say next")
        #expect(item.askedAt == 512)
        #expect(item.id == live.id.uuidString)
        #expect(MeetingQAItem(card: live, afterTheMeeting: true).askedAt == nil)
        #expect(MeetingQAItem(card: live, afterTheMeeting: true).title == "Question")
    }

    @Test func aCardStillWritingIsInFlight() {
        var streaming = AnswerCard(action: .explain, askedAt: 1)
        #expect(MeetingQAItem(card: streaming).isInFlight)
        streaming.apply(.answer("partial"))
        #expect(MeetingQAItem(card: streaming).isInFlight)
        streaming.interrupt()
        #expect(!MeetingQAItem(card: streaming).isInFlight)
    }
}

@Suite("Summary document body")
struct SummaryDocumentBodyTests {
    private let document = MeetingSummaryParser.document(
        title: "Design review",
        startedAt: referenceDate,
        timeZone: utc,
        body: "## Summary\n\nWe agreed.\n\n## Action items\n\n- [ ] **Me**: Send the quote"
    )

    @Test func dropsTheTitleAndTheDateLine() {
        #expect(MeetingSummaryParser.body(ofDocument: document) == "## Summary\n\nWe agreed.\n\n## Action items\n\n- [ ] **Me**: Send the quote")
    }

    @Test func canKeepTheDateLine() {
        let body = MeetingSummaryParser.body(ofDocument: document, keepingDate: true)
        #expect(body.hasPrefix("_2026-11-18 11:06_\n\n## Summary"))
    }

    @Test func aDocumentWithoutATitleIsLeftAlone() {
        #expect(MeetingSummaryParser.body(ofDocument: "## Summary\n\nText") == "## Summary\n\nText")
        #expect(MeetingSummaryParser.body(ofDocument: "") == "")
    }

    @Test func anItalicFirstLineThatIsNotADateStays() {
        #expect(MeetingSummaryParser.body(ofDocument: "# Title\n\n_Short version._\n\nBody") == "_Short version._\n\nBody")
    }
}

@Suite("Meeting detail")
struct MeetingDetailTests {
    private func makeFolder(in temp: TemporaryDirectory, meeting: Meeting) throws -> MeetingFolder {
        try MeetingStore(root: temp.url, timeZone: utc).createMeeting(meeting)
    }

    private func writeJournal(_ folder: MeetingFolder) throws {
        let writer = try MeetingJournalWriter(url: folder.journalFile)
        try writer.append(.started(MeetingFixture.header))
        try writer.append(.segment(MeetingFixture.them(0, 1, 5, "So the key is per customer, right?")))
        try writer.append(.segment(MeetingFixture.me(0, 6, 9, "Yes, per customer.")))
        try writer.append(.ended(at: 30, reason: "user"))
        writer.close()
    }

    @Test func readsTheSummaryTheTranscriptAndTheAnswers() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let meeting = Meeting(title: "Design review", otherPartyName: "Ana")
        let folder = try makeFolder(in: temp, meeting: meeting)
        try writeJournal(folder)
        try MeetingFolderWriter.write(
            MeetingSummaryParser.document(
                title: "Design review", startedAt: meeting.startedAt, timeZone: utc,
                body: "## Summary\n\nPer customer.\n\n## Action items\n\n- [ ] **Me**: Send the quote (due: 2026-12-04) [12:34]\n- [ ] **Ana**: Confirm refunds"
            ),
            to: folder.summaryFile
        )
        var card = AnswerCard(action: .answerLastQuestion, askedAt: 5)
        card.apply(.finished(text: "Yes, per customer.", usage: ClaudeTurnUsage(), firstTokenLatency: nil, duration: 1))
        try MeetingFolderWriter.write(
            MeetingAssistantLog.fileHeader + MeetingAssistantLog.entry(for: card), to: folder.assistantFile
        )

        let detail = MeetingDetail.load(folder: folder, meeting: meeting)

        // The screen leaves out the first "Summary" heading (the segment is called that); the file keeps it.
        #expect(detail.summary?.hasPrefix("## Summary") == false)
        #expect(detail.summaryDocument?.contains("## Summary") == true)
        #expect(detail.summaryDocument?.hasPrefix("# Design review") == true)
        #expect(detail.actionItems.map(\.title) == ["Send the quote", "Confirm refunds"])
        #expect(detail.actionItems.first?.isMine == true)
        #expect(detail.names == SpeakerNames(me: "Me", them: "Ana"))
        #expect(detail.turns.map(\.speaker) == [.them, .me])
        #expect(detail.turns.first?.text == "So the key is per customer, right?")
        #expect(detail.answers.map(\.text) == ["Yes, per customer."])
    }

    @Test func aMeetingWithNoFilesYetOpensEmpty() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let meeting = Meeting(title: "Quick call")
        let detail = MeetingDetail.load(folder: try makeFolder(in: temp, meeting: meeting), meeting: meeting)

        #expect(detail.summary == nil)
        #expect(detail.turns.isEmpty)
        #expect(detail.answers.isEmpty)
        #expect(detail.actionItems.isEmpty)
        #expect(detail.names.them == "Them")
    }

    @Test func anEmptySummaryFileCountsAsNone() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let meeting = Meeting(title: "Quick call")
        let folder = try makeFolder(in: temp, meeting: meeting)
        try MeetingFolderWriter.write("\n\n", to: folder.summaryFile)

        #expect(MeetingDetail.load(folder: folder, meeting: meeting).summary == nil)
    }

    @Test func aSummaryWithoutActionItemsHasNone() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let meeting = Meeting(title: "Quick call")
        let folder = try makeFolder(in: temp, meeting: meeting)
        try MeetingFolderWriter.write(
            MeetingSummaryParser.document(title: "Quick call", startedAt: meeting.startedAt, timeZone: utc, body: "## Summary\n\nShort.\n\n## Action items\n\n-"),
            to: folder.summaryFile
        )

        #expect(MeetingDetail.load(folder: folder, meeting: meeting).actionItems.isEmpty)
    }
}

@Suite("Meeting export")
struct MeetingExportTests {
    private let meeting = Meeting(title: "Design review: onboarding", startedAt: referenceDate)
    private let items = [
        MeetingActionItem(owner: "Me", title: "Send the revised quote", due: "2026-12-04", time: "12:34", isMine: true),
        MeetingActionItem(owner: "Ana", title: "Confirm whether refunds are covered", time: "31:05"),
        MeetingActionItem(title: "Book the follow-up")
    ]

    @Test func onlyTheUsersOwnItemsAreTickedByDefault() {
        #expect(MeetingExport.defaultSelection(of: items) == [0])
        #expect(MeetingExport.defaultSelection(of: []).isEmpty)
    }

    @Test func oneParentTaskCarriesTheMeetingTagAndEveryChosenItem() {
        let task = MeetingExport.task(for: meeting, items: items, now: referenceDate, timeZone: utc)

        #expect(task.title == "Design review: onboarding #meeting")
        #expect(task.tags == ["meeting"])
        #expect(task.titleWithoutTags == "Design review: onboarding")
        #expect(task.children.count == 3)
        #expect(task.notes == "Action items from the meeting on 2026-11-18 11:06.")
        #expect(task.children.allSatisfy { !$0.isDone && $0.children.isEmpty })
    }

    @Test func aChildNamesItsOwnerOnlyWhenItIsSomeoneElse() {
        let task = MeetingExport.task(for: meeting, items: items, now: referenceDate, timeZone: utc)

        // The date is the task's own due date now (see "Due dates from a meeting"), so the title is not repeated with it.
        #expect(task.children[0].title == "Send the revised quote")
        #expect(task.children[1].title == "Ana: Confirm whether refunds are covered")
        #expect(task.children[2].title == "Book the follow-up")
    }

    @Test func theNotesKeepTheOwnerTheDueDateAndTheTime() {
        let task = MeetingExport.task(for: meeting, items: items, now: referenceDate, timeZone: utc)

        #expect(task.children[0].notes == "Owner: Me\nDue: 2026-12-04\nFrom \u{201C}Design review: onboarding\u{201D} at 12:34.")
        #expect(task.children[2].notes == "From \u{201C}Design review: onboarding\u{201D}.")
    }

    @Test func aMeetingWithoutATitleStillNamesTheTask() {
        let task = MeetingExport.task(for: Meeting(title: "  "), items: [], now: referenceDate)
        #expect(task.title == "Untitled meeting #meeting")
        #expect(task.children.isEmpty)
    }

    @Test func aTitleSpreadOverLinesStaysOnOne() {
        let task = MeetingExport.task(for: Meeting(title: "Weekly\nsync"), items: [], now: referenceDate)
        #expect(task.title == "Weekly sync #meeting")
    }

    @Test func theNoteHoldsTheSummaryUnderTheMeetingsTitle() {
        let document = MeetingSummaryParser.document(
            title: "Design review: onboarding", startedAt: referenceDate, timeZone: utc, body: "## Summary\n\nWe agreed."
        )
        let note = MeetingExport.note(for: meeting, summaryDocument: document, now: referenceDate)

        #expect(note.title == "Design review: onboarding")
        #expect(note.body == "_2026-11-18 11:06_\n\n## Summary\n\nWe agreed.")
        #expect(note.kind == .note)
        #expect(note.createdAt == referenceDate)
    }
}

@Suite("Meeting history")
struct MeetingHistoryTests {
    private let calendar = utcCalendar
    private let now = referenceDate

    private func day(_ offset: Int, hour: Int = 9) -> Date {
        let start = calendar.startOfDay(for: now)
        let shifted = calendar.date(byAdding: .day, value: offset, to: start) ?? start
        return shifted.addingTimeInterval(TimeInterval(hour * 3_600))
    }

    @Test func daysAreNamedRelativeToToday() {
        #expect(MeetingHistory.dayTitle(day(0), now: now, calendar: calendar) == "Today")
        #expect(MeetingHistory.dayTitle(day(-1), now: now, calendar: calendar) == "Yesterday")
        #expect(MeetingHistory.dayTitle(day(-6), now: now, calendar: calendar) == "Thu 12 Nov")
        #expect(MeetingHistory.dayTitle(day(-400), now: now, calendar: calendar).hasSuffix("2025"))
    }

    @Test func meetingsGroupByDayNewestFirstKeepingTheirOrder() {
        let dates = [day(0, hour: 15), day(0, hour: 9), day(-1, hour: 16), day(-3)]
        let groups = MeetingHistory.groups(Array(dates.enumerated()), startedAt: { $0.element }, now: now, calendar: calendar)

        #expect(groups.map(\.title) == ["Today", "Yesterday", "Sun 15 Nov"])
        #expect(groups.map { $0.items.map(\.offset) } == [[0, 1], [2], [3]])
    }

    @Test func aListOutOfOrderStillGroupsNewestDayFirst() {
        let dates = [day(-2), day(0), day(-2, hour: 17)]
        let groups = MeetingHistory.groups(dates, startedAt: { $0 }, now: now, calendar: calendar)
        #expect(groups.map(\.title) == ["Today", "Mon 16 Nov"])
        #expect(groups.last?.items.count == 2)
    }

    @Test func noMeetingsMakeNoGroups() {
        #expect(MeetingHistory.groups([Date](), startedAt: { $0 }, now: now, calendar: calendar).isEmpty)
    }

    @Test func durationsReadInTheLargestSensibleUnit() {
        #expect(MeetingHistory.duration(0) == nil)
        #expect(MeetingHistory.duration(35) == "35 s")
        #expect(MeetingHistory.duration(42 * 60) == "42 min")
        #expect(MeetingHistory.duration(65 * 60) == "1 h 5 min")
        #expect(MeetingHistory.duration(2 * 3_600) == "2 h")
        #expect(MeetingHistory.duration(.nan) == nil)
    }

    @Test func aRowSaysWhenAnInterruptedMeetingStopped() {
        var meeting = Meeting(title: "1:1", startedAt: day(0, hour: 22), state: .interrupted)
        meeting.transcript = MeetingTranscriptStats(durationSeconds: 10 * 60)
        #expect(MeetingHistory.rowDetail(for: meeting, calendar: calendar) == "22:00 · Interrupted at 22:10")

        meeting.endedAt = day(0, hour: 22).addingTimeInterval(23 * 60)
        #expect(MeetingHistory.rowDetail(for: meeting, calendar: calendar) == "22:00 · Interrupted at 22:23")
    }

    @Test func aFinishedRowShowsItsLength() {
        var meeting = Meeting(title: "Sync", startedAt: day(0, hour: 14), state: .summarized)
        meeting.transcript = MeetingTranscriptStats(durationSeconds: 42 * 60)
        #expect(MeetingHistory.rowDetail(for: meeting, calendar: calendar) == "14:00 · 42 min")
        meeting.transcript = MeetingTranscriptStats()
        #expect(MeetingHistory.rowDetail(for: meeting, calendar: calendar) == "14:00")
    }

    @Test func theHeaderLineLeavesOutWhatIsMissing() {
        var meeting = Meeting(
            title: "Client call", startedAt: day(-1, hour: 14), state: .summarized,
            spokenLanguage: .portugueseBrazil,
            preset: MeetingPresetReference(id: UUID(), name: "Client call")
        )
        meeting.transcript = MeetingTranscriptStats(durationSeconds: 42 * 60)
        meeting.usage = MeetingUsage(inputTokens: 9_000, outputTokens: 3_400)
        #expect(MeetingHistory.headerLine(for: meeting, calendar: calendar) == "Tue 17 Nov · 14:00 · 42 min · PT · Client call")
        // The tokens are a detail for a tooltip, not for the line.
        #expect(MeetingHistory.tokenText(for: meeting.usage) == "12K tokens")

        let bare = Meeting(title: "Quick", startedAt: day(0, hour: 8))
        #expect(MeetingHistory.headerLine(for: bare, calendar: calendar) == "Wed 18 Nov · 08:00 · EN")
    }
}

@Suite("Meeting search")
struct MeetingSearchTests {
    private let meetings = [
        MeetingSearchDocument(id: "a", title: "Design review: onboarding", otherParty: "Ana", preview: "Keys are scoped per customer for 24 hours."),
        MeetingSearchDocument(id: "b", title: "Weekly sync", otherParty: "", preview: "Roadmap and hiring."),
        MeetingSearchDocument(id: "c", title: "", otherParty: "Bruno", preview: "")
    ]

    @Test func aMeetingIsFoundByItsTitle() {
        let results = Search.run(query: "onboarding", tasks: [], notes: [], meetings: meetings)
        #expect(results.map(\.id) == ["meeting-a"])
        #expect(results.first?.target == .meeting(id: "a"))
        #expect(results.first?.subtitle == "Keys are scoped per customer for 24 hours.")
    }

    @Test func aSummaryPreviewAndTheOtherSideAreSearchedToo() {
        #expect(Search.run(query: "hiring", tasks: [], notes: [], meetings: meetings).map(\.id) == ["meeting-b"])
        #expect(Search.run(query: "bruno", tasks: [], notes: [], meetings: meetings).map(\.id) == ["meeting-c"])
        #expect(Search.run(query: "ana customer", tasks: [], notes: [], meetings: meetings).map(\.id) == ["meeting-a"])
    }

    @Test func aMeetingWithoutATitleIsNamedLikeTheList() {
        #expect(Search.run(query: "bruno", tasks: [], notes: [], meetings: meetings).first?.title == "Untitled meeting")
    }

    @Test func titleMatchesComeBeforeMatchesInTheSummary() {
        let notes = [Note(title: "Sync notes", body: "")]
        let documents = [
            MeetingSearchDocument(id: "x", title: "Retro", preview: "We talked about the sync."),
            MeetingSearchDocument(id: "y", title: "Sync with Ana")
        ]
        let results = Search.run(query: "sync", tasks: [], notes: notes, meetings: documents)
        #expect(results.map(\.id).first == "note-\(notes[0].id.uuidString)" || results.map(\.id).first == "meeting-y")
        #expect(results.map(\.id).last == "meeting-x")
    }

    @Test func leavingMeetingsOutKeepsTheOldBehaviour() {
        #expect(Search.run(query: "onboarding", tasks: [], notes: []).isEmpty)
    }

    @Test func theListFilterMatchesAnyOfTheThreeFields() {
        #expect(meetings[0].matches("ana"))
        #expect(meetings[0].matches("scoped onboarding"))
        #expect(!meetings[0].matches("hiring"))
        #expect(meetings[1].matches("   "))
        #expect(meetings[2].matches("BRUNO"))
    }
}

@Suite("Searching what a meeting says")
struct MeetingTextSearchTests {
    private let summary = """
    # Design review

    _2026-11-27 14:30_

    ## Summary

    The team agreed to scope idempotency keys per customer.

    ## Decisions

    - Keys expire after 24 hours.
    - The web checkout ships first.
    """

    private let transcript = """
    # Design review

    _2026-11-27 14:30_

    **[00:12] Ana:** So what happens after a refund is issued?
    **[00:20] Me:** I will check with the payments team.
    """

    @Test func theFirstLineWithEveryTermIsShownWithoutItsMarkdown() throws {
        let found = try #require(MeetingTextSearch.match(summary: summary, transcript: transcript, query: "keys expire"))
        #expect(found.source == .summary)
        #expect(found.line == "Keys expire after 24 hours.")
    }

    @Test func whatWasOnlySaidIsFoundInTheTranscript() throws {
        let found = try #require(MeetingTextSearch.match(summary: summary, transcript: transcript, query: "refund"))
        #expect(found.source == .transcript)
        #expect(found.line.contains("refund is issued"))
    }

    @Test func searchIgnoresCaseAndAccents() throws {
        let found = try #require(MeetingTextSearch.match(summary: "## Resumo\n\nDecisão sobre cobrança em duplicidade.", transcript: nil, query: "DECISAO duplicidade"))
        #expect(found.line == "Decisão sobre cobrança em duplicidade.")
    }

    @Test func termsSaidInDifferentLinesStillFindThePlaceOfTheFirst() throws {
        let found = try #require(MeetingTextSearch.match(summary: summary, transcript: nil, query: "checkout customer"))
        #expect(found.line.contains("customer") || found.line.contains("checkout"))
    }

    @Test func aTermThatIsNowhereFindsNothing() {
        #expect(MeetingTextSearch.match(summary: summary, transcript: transcript, query: "kubernetes") == nil)
        #expect(MeetingTextSearch.match(summary: summary, transcript: transcript, query: "refund kubernetes") == nil)
        #expect(MeetingTextSearch.match(summary: summary, transcript: transcript, query: "   ") == nil)
        #expect(MeetingTextSearch.match(summary: nil, transcript: nil, query: "keys") == nil)
    }

    @Test func theTitleAndTheDateLineAreNotContentToFind() {
        #expect(MeetingTextSearch.match(summary: summary, transcript: nil, query: "2026-11-27") == nil)
        #expect(MeetingTextSearch.match(summary: nil, transcript: transcript, query: "Design review") != nil)
    }

    @Test func aLongLineIsCutAroundTheMatch() throws {
        let long = String(repeating: "word ", count: 80) + "needle " + String(repeating: "more ", count: 80)
        let found = try #require(MeetingTextSearch.match(summary: long, transcript: nil, query: "needle"))
        #expect(found.line.contains("needle"))
        #expect(found.line.count < 160)
        #expect(found.line.hasPrefix("…"))
    }

    @Test func aMatchInTheTranscriptKnowsWhenItWasSaid() throws {
        // The format transcript.md really has: no bold, the time in brackets first.
        let plain = """
        # Design review

        _2026-11-27 14:30_

        [0:12] Ana: So what happens after a refund is issued?
        [1:02:03] Me: I will check with the payments team.
        """
        let early = try #require(MeetingTextSearch.match(summary: nil, transcript: plain, query: "refund"))
        #expect(early.source == .transcript)
        #expect(early.time == 12)
        let late = try #require(MeetingTextSearch.match(summary: nil, transcript: plain, query: "payments team"))
        #expect(late.time == 3_723)
        // The bold the older fixture above uses is tolerated too.
        #expect(try #require(MeetingTextSearch.match(summary: nil, transcript: transcript, query: "refund")).time == 12)
    }

    @Test func aMarkerLineIsAPositionToo() throws {
        let text = "# Title\n\n_2026-11-27 14:30_\n\n[0:30] Me: Hello.\n_[0:45] Recording paused_\n[1:20] Me: Back."
        let found = try #require(MeetingTextSearch.match(summary: nil, transcript: text, query: "paused"))
        #expect(found.time == 45)
    }

    @Test func aLineWithoutATimeHasNoTimeToOpenAt() throws {
        let text = "# Title\n\n_2026-11-27 14:30_\n\nNotes typed by hand, with no time in front: the refund."
        let found = try #require(MeetingTextSearch.match(summary: nil, transcript: text, query: "refund"))
        #expect(found.source == .transcript)
        #expect(found.time == nil)
        #expect(MeetingTextSearch.leadingTime(of: "[soon] Ana: hi") == nil)
        #expect(MeetingTextSearch.leadingTime(of: "[12] Ana: hi") == nil)
        #expect(MeetingTextSearch.leadingTime(of: "Ana said [12:34] was late") == nil)
        #expect(MeetingTextSearch.leadingTime(of: "") == nil)
    }

    @Test func aMatchInTheSummaryHasNoTimeEvenWhenTheLineCitesOne() throws {
        let cited = "## Action items\n\n- Send the spec to Ana [12:34]"
        let found = try #require(MeetingTextSearch.match(summary: cited, transcript: nil, query: "spec"))
        #expect(found.source == .summary)
        #expect(found.time == nil)
    }

    @Test func termsSaidInDifferentLinesOpenAtTheLineOfTheFirst() throws {
        let text = "# T\n\n_2026-11-27 14:30_\n\n[0:10] Ana: The refund is open.\n[2:00] Me: The checkout ships first."
        let found = try #require(MeetingTextSearch.match(summary: nil, transcript: text, query: "refund checkout"))
        #expect(found.time == 10)
    }

    @Test func aQueryWithAccentsFindsTextWithOrWithoutThem() throws {
        // The file is folded once and searched as a whole before any line is read, so the folding has
        // to be the one the line pass uses: neither case nor accents matter, in either direction.
        let portuguese = "## Resumo\n\nA decisão sobre a cobrança em duplicidade fica para a reunião de quinta."
        let plain = try #require(MeetingTextSearch.match(summary: portuguese, transcript: nil, query: "cobranca DUPLICIDADE reuniao"))
        #expect(plain.line.contains("cobrança em duplicidade"))
        let accented = try #require(MeetingTextSearch.match(summary: "Decisao sobre cobranca, digitada sem acentos.", transcript: nil, query: "DECISÃO cobrança"))
        #expect(accented.line == "Decisao sobre cobranca, digitada sem acentos.")
        #expect(MeetingTextSearch.match(summary: portuguese, transcript: nil, query: "cobrança reunioes") == nil)
    }

    @Test func wordsSaidInDifferentLinesStillMatchAsTheyAlwaysDid() throws {
        // Every word has to be somewhere in the file, and the line shown is the first with the first
        // word: the whole-file check only turns away files the line pass would also have turned away.
        let text = "# T\n\n_2026-11-27 14:30_\n\n[0:10] Ana: The refund is open.\n[2:00] Me: The checkout ships first."
        let both = try #require(MeetingTextSearch.match(summary: nil, transcript: text, query: "checkout refund"))
        #expect(both.line.contains("checkout"))
        #expect(both.time == 120)
        #expect(MeetingTextSearch.match(summary: nil, transcript: text, query: "checkout kubernetes") == nil)
    }

    @Test func aWordWithMarkdownInsideItIsStillFound() throws {
        // The line pass strips the markers first, so "bold" is in the line `bo**ld**` and not in the file as written.
        let found = try #require(MeetingTextSearch.match(summary: "## Notes\n\nThe word is bo**ld** here.", transcript: nil, query: "bold"))
        #expect(found.line == "The word is bold here.")
    }

    @Test func aPreparedQueryIsTheSameAsTheText() {
        let query = MeetingTextQuery("  Refund   ISSUED ")
        #expect(query.terms == ["Refund", "ISSUED"])
        #expect(!query.isEmpty)
        #expect(MeetingTextQuery("   ").isEmpty)
        #expect(MeetingTextSearch.match(summary: summary, transcript: transcript, query: query)
            == MeetingTextSearch.match(summary: summary, transcript: transcript, query: "  Refund   ISSUED "))
    }

    private func meeting(_ name: String, in directory: TemporaryDirectory, summary: String?, transcript: String?) throws -> MeetingFolder {
        let folder = MeetingFolder(url: directory.url.appendingPathComponent(name, isDirectory: true))
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        if let summary { try MeetingFolderWriter.write(summary, to: folder.summaryFile) }
        if let transcript { try MeetingFolderWriter.write(transcript, to: folder.transcriptFile) }
        return folder
    }

    @Test func aScanFindsTheMeetingsThatHaveTheWords() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let folders = [
            (id: "a", folder: try meeting("a", in: directory, summary: summary, transcript: transcript)),
            (id: "b", folder: try meeting("b", in: directory, summary: "## Other\n\nNothing about it.", transcript: nil)),
            (id: "c", folder: try meeting("c", in: directory, summary: nil, transcript: transcript))
        ]
        let found = MeetingTextSearch.scan(folders, for: MeetingTextQuery("refund"))
        #expect(Set(found.keys) == ["a", "c"])
        #expect(found["a"]?.source == .transcript)
        #expect(MeetingTextSearch.scan(folders, for: MeetingTextQuery("kubernetes")).isEmpty)
        #expect(MeetingTextSearch.scan(folders, for: MeetingTextQuery("  ")).isEmpty)
    }

    @Test func aScanStopsWhenItsTaskIsCancelled() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let folders = try (0..<20).map { index in
            (id: "m\(index)", folder: try meeting("m\(index)", in: directory, summary: summary, transcript: nil))
        }
        let query = MeetingTextQuery("idempotency")
        #expect(MeetingTextSearch.scan(folders, for: query).count == 20)

        // Cancelled before it starts looking: the next keystroke has no use for this scan's result.
        let task = Task { () -> [String: MeetingContentMatch] in
            try? await Task.sleep(for: .seconds(30))
            return MeetingTextSearch.scan(folders, for: query)
        }
        task.cancel()
        let found = await task.value
        #expect(found.isEmpty)
    }

    @Test func theFilesOfAFolderAreRead() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let folder = MeetingFolder(url: directory.url.appendingPathComponent("meeting", isDirectory: true))
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        try MeetingFolderWriter.write(summary, to: folder.summaryFile)
        try MeetingFolderWriter.write(transcript, to: folder.transcriptFile)
        #expect(MeetingTextSearch.search(folder: folder, query: "idempotency")?.source == .summary)
        #expect(MeetingTextSearch.search(folder: folder, query: "payments team")?.source == .transcript)
        #expect(MeetingTextSearch.search(folder: folder, query: "nothing like this") == nil)
        let empty = MeetingFolder(url: directory.url.appendingPathComponent("none", isDirectory: true))
        #expect(MeetingTextSearch.search(folder: empty, query: "keys") == nil)
    }
}

@Suite("The detail of a summary")
struct MeetingSummaryLayoutTests {
    private let body = """
    ## Summary

    The team agreed on keys per customer.

    ## Decisions

    - Keys expire after 24 hours.

    ## Action items

    - [ ] **Me**: Send the spec to Ana (due: 2026-12-04) [12:34]
    - [ ] **Ana**: Confirm refunds [31:05]

    ## Open questions

    - Does the key cover refunds?
    """

    @Test func theSectionOfActionItemsIsSeparatedFromWhatSurroundsIt() {
        let layout = MeetingSummaryLayout.split(body)
        #expect(layout.actionHeading == "Action items")
        #expect(layout.items.map(\.title) == ["Send the spec to Ana", "Confirm refunds"])
        #expect(layout.items[0].due == "2026-12-04")
        #expect(layout.items[0].time == "12:34")
        #expect(layout.before.hasPrefix("## Summary"))
        #expect(layout.before.hasSuffix("- Keys expire after 24 hours."))
        #expect(layout.after.hasPrefix("## Open questions"))
        #expect(layout.leftover.isEmpty)
    }

    @Test func aPortugueseHeadingIsFoundToo() {
        let layout = MeetingSummaryLayout.split("## Resumo\n\nTexto.\n\n## Itens de ação\n\n- [ ] **Eu**: Enviar o documento\n\n## Perguntas em aberto\n\n-")
        #expect(layout.actionHeading == "Itens de ação")
        #expect(layout.items.map(\.title) == ["Enviar o documento"])
        #expect(layout.items.first?.isMine == true)
    }

    @Test func aSectionThatSaysNothingKeepsItsDash() {
        let layout = MeetingSummaryLayout.split("## Summary\n\nText.\n\n## Action items\n\n-\n\n## Open questions\n\n-")
        #expect(layout.items.isEmpty)
        #expect(layout.leftover == "-")
        #expect(layout.actionHeading == "Action items")
    }

    @Test func withoutTheSectionEverythingIsBefore() {
        let text = "## Summary\n\nJust this."
        #expect(MeetingSummaryLayout.split(text) == MeetingSummaryLayout(before: text))
    }

    @Test func aFirstSummaryHeadingIsDroppedBecauseTheSegmentIsCalledThat() {
        #expect(MeetingSummaryParser.droppingLeadingSummaryHeading(from: "## Summary\n\nThe team agreed.") == "The team agreed.")
        #expect(MeetingSummaryParser.droppingLeadingSummaryHeading(from: "\n## **Resumo**\n\nO time decidiu.") == "O time decidiu.")
        #expect(MeetingSummaryParser.droppingLeadingSummaryHeading(from: "## Decisions\n\n- One") == "## Decisions\n\n- One")
        #expect(MeetingSummaryParser.droppingLeadingSummaryHeading(from: "The team agreed.") == "The team agreed.")
    }

    @Test func theDetailShowsTheSummaryWithoutThatHeading() {
        let document = MeetingSummaryParser.document(title: "Design review", startedAt: referenceDate, timeZone: TimeZone(secondsFromGMT: 0) ?? .current, body: body)
        let detail = MeetingDetail(summaryDocument: document)
        #expect(detail.summary?.hasPrefix("The team agreed on keys per customer.") == true)
        #expect(detail.summaryDocument?.contains("## Summary") == true)
    }
}

@Suite("Moments and dates in a summary")
struct MeetingTimecodeTests {
    @Test func aTimecodeIsMinutesAndSecondsOrHoursToo() {
        #expect(MeetingTimecode.seconds(from: "12:34") == 754)
        #expect(MeetingTimecode.seconds(from: "1:02:03") == 3_723)
        #expect(MeetingTimecode.seconds(from: "12") == nil)
        #expect(MeetingTimecode.seconds(from: "ab:cd") == nil)
        #expect(MeetingTimecode.seconds(from: "1::3") == nil)
    }

    @Test func aLinkCarriesTheMomentAndNothingElseOpensIt() throws {
        let url = try #require(MeetingTimecode.url(forSeconds: 754))
        #expect(MeetingTimecode.seconds(of: url) == 754)
        #expect(MeetingTimecode.seconds(of: URL(string: "https://example.com/?t=5")!) == nil)
    }

    @Test func referencesAreFoundWhereTheyStand() {
        let found = MeetingTimecode.references(in: "Keys expire [12:34] and refunds [1:02:03], not [soon].")
        #expect(found.map(\.seconds) == [754, 3_723])
        #expect(found.map(\.offset) == [12, 32])
        #expect(found.map(\.length) == [7, 9])
        #expect(MeetingTimecode.references(in: "nothing here").isEmpty)
    }

    @Test func aDueDateReadsInThePersonsOwnRegion() {
        let utc = TimeZone(secondsFromGMT: 0) ?? .current
        #expect(MeetingDueDate.display("2026-12-04", locale: Locale(identifier: "en_US"), timeZone: utc) == "Dec 4, 2026")
        #expect(MeetingDueDate.display("2026-12-04", locale: Locale(identifier: "en_GB"), timeZone: utc) == "4 Dec 2026")
        #expect(MeetingDueDate.display("2026-12-04", locale: Locale(identifier: "pt_BR"), timeZone: utc).contains("2026"))
        #expect(MeetingDueDate.display("next Friday", locale: Locale(identifier: "en_US"), timeZone: utc) == "next Friday")
    }
}
