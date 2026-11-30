import Foundation
import Testing
@testable import TaskBarCore

/// The second pass over finished speech: how its text is kept beside the live recogniser's, in the
/// journal, through the echo filter and in what the assistant is told.
@Suite("Meeting refinement")
struct MeetingRefinementTests {
    private func journalURL(_ temp: TemporaryDirectory) -> URL {
        temp.url.appendingPathComponent("meeting/.taskbar/segments.jsonl")
    }

    private let heard = "vamos abrir um pulo recu este"
    private let better = "Vamos abrir um pull request."

    // MARK: The segment

    @Test func replacingTheTextKeepsWhatTheLiveRecogniserWrote() {
        let segment = MeetingFixture.me(0, 1, 4, heard)
        let revised = segment.replacingText(with: better, by: SegmentRefinement.whisper)
        #expect(revised.text == better)
        #expect(revised.recognizedText == heard)
        #expect(revised.refinement == SegmentRefinement(engine: "whisper", original: heard))
        #expect(revised.words == segment.words)
        #expect(segment.recognizedText == heard)
    }

    @Test func aSecondReplacementKeepsTheFirstOriginal() {
        let once = MeetingFixture.me(0, 1, 4, heard).replacingText(with: "first", by: "whisper")
        let twice = once.replacingText(with: "second", by: "whisper")
        #expect(twice.text == "second")
        #expect(twice.recognizedText == heard)
    }

    @Test func wordsAreCountedFromTheTextThatStands() {
        let segment = MeetingFixture.me(0, 1, 4, heard)   // 6 timed words
        #expect(segment.wordCount == 6)
        let revised = segment.replacingText(with: better, by: "whisper")
        #expect(revised.wordCount == 5)
    }

    @Test func aSegmentWithoutARefinementEncodesAsItAlwaysDid() throws {
        let data = try JSONEncoder().encode(MeetingFixture.me(0, 1, 4, "hello there"))
        let json = String(decoding: data, as: UTF8.self)
        #expect(!json.contains("refinement"))
        #expect(try JSONDecoder().decode(TranscriptSegment.self, from: data) == MeetingFixture.me(0, 1, 4, "hello there"))
    }

    @Test func aRefinedSegmentRoundTrips() throws {
        let segment = MeetingFixture.them(3, 1, 4, heard).replacingText(with: better, by: "whisper")
        let data = try JSONEncoder().encode(segment)
        #expect(try JSONDecoder().decode(TranscriptSegment.self, from: data) == segment)
    }

    // MARK: The journal

    @Test func aRevisionLineIsReadBackAsTheSegmentWithBothTexts() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = journalURL(temp)
        let segment = MeetingFixture.segment(.them, 0, 1, 4, heard, language: .portugueseBrazil)
        let writer = try MeetingJournalWriter(url: url)
        try writer.append(.started(MeetingFixture.header))
        try writer.append(.segment(segment))
        try writer.append(.segment(MeetingFixture.me(0, 5, 6, "certo")))
        try writer.append(.revision(SegmentRevision(speaker: .them, sequence: 0, text: better, engine: "whisper", at: 5.5)))
        try writer.append(.ended(at: 9, reason: "user"))
        writer.close()

        let journal = try MeetingJournalReader.read(at: url)
        #expect(journal.segments.count == 2)
        let revised = try #require(journal.segments.first)
        #expect(revised.text == better)
        #expect(revised.recognizedText == heard)
        #expect(revised.refinement?.engine == "whisper")
        #expect(journal.segments[1].refinement == nil)
        #expect(journal.discardedLines == 0)
    }

    @Test func theLastRevisionWinsAndTheLiveTextIsStillTheOriginal() throws {
        var data = Data()
        for event in [
            MeetingJournalEvent.segment(MeetingFixture.me(0, 1, 4, heard)),
            .revision(SegmentRevision(speaker: .me, sequence: 0, text: "first", engine: "whisper", at: 5)),
            .revision(SegmentRevision(speaker: .me, sequence: 0, text: "second", engine: "whisper", at: 6))
        ] {
            data.append(try Self.line(event))
        }
        let segment = try #require(MeetingJournalReader.parse(data).segments.first)
        #expect(segment.text == "second")
        #expect(segment.recognizedText == heard)
    }

    @Test func aRevisionOfASegmentThatIsNotThereChangesNothingAndIsNotAnError() throws {
        var data = Data()
        data.append(try Self.line(.segment(MeetingFixture.me(0, 1, 4, "hello"))))
        data.append(try Self.line(.revision(SegmentRevision(speaker: .them, sequence: 9, text: "x", engine: "whisper", at: 5))))
        let journal = MeetingJournalReader.parse(data)
        #expect(journal.segments == [MeetingFixture.me(0, 1, 4, "hello")])
        #expect(journal.discardedLines == 0)
    }

    @Test func aJournalWrittenBeforeRevisionsExistedStillLoads() throws {
        let old = """
        {"type":"start","v":1,"id":"11111111-2222-3333-4444-555555555555","startedAt":"2026-11-18T11:06:40Z","languages":{"me":"pt-BR"}}
        {"type":"segment","speaker":"me","n":0,"start":1,"end":2,"language":"pt-BR","text":"bom dia","words":[[1,2,"bom dia"]]}
        {"type":"end","at":5,"reason":"user"}
        """
        let journal = MeetingJournalReader.parse(Data(old.utf8))
        #expect(journal.segments.count == 1)
        #expect(journal.segments[0].refinement == nil)
        #expect(journal.segments[0].text == "bom dia")
    }

    @Test func anOlderReaderWouldSkipTheRevisionAndKeepTheLiveText() throws {
        // What a version without this feature does with the line: an unknown type is skipped, so the
        // transcript is the live recogniser's. The live text is never taken out of the journal.
        var data = Data(#"{"type":"segment","speaker":"me","n":0,"start":1,"end":2,"language":"pt-BR","text":"bom dia"}"#.utf8)
        data.append(UInt8(ascii: "\n"))
        data.append(Data(#"{"type":"revision","speaker":"me","n":0,"text":"Bom dia.","engine":"whisper","at":3}"#.utf8))
        data.append(UInt8(ascii: "\n"))
        let journal = MeetingJournalReader.parse(data)
        #expect(journal.segments.first?.recognizedText == "bom dia")
        #expect(journal.segments.first?.text == "Bom dia.")
    }

    @Test func aRevisionLineHasTheDocumentedShape() throws {
        let line = String(decoding: try Self.line(.revision(
            SegmentRevision(speaker: .them, sequence: 4, text: "Deploy.", engine: "whisper", at: 12.3456)
        )), as: UTF8.self)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(object["type"] as? String == "revision")
        #expect(object["speaker"] as? String == "them")
        #expect(object["n"] as? Int == 4)
        #expect(object["text"] as? String == "Deploy.")
        #expect(object["engine"] as? String == "whisper")
        #expect(object["at"] as? Double == 12.346)
    }

    @Test func aTornRevisionLineAtTheEndIsNotCounted() {
        var data = Data(#"{"type":"segment","speaker":"me","n":0,"start":1,"end":2,"text":"oi"}"#.utf8)
        data.append(UInt8(ascii: "\n"))
        data.append(Data(#"{"type":"revision","speaker":"me","n":0,"te"#.utf8))
        let journal = MeetingJournalReader.parse(data)
        #expect(journal.discardedLines == 0)
        #expect(journal.segments.first?.text == "oi")
    }

    private static func line(_ event: MeetingJournalEvent) throws -> Data {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = temp.url.appendingPathComponent("one.jsonl")
        let writer = try MeetingJournalWriter(url: url)
        try writer.append(event)
        writer.close()
        return try Data(contentsOf: url)
    }

    // MARK: The echo filter

    private let echoFilter = EchoFilter()

    @Test func theEchoFilterDecidesOnTheLiveWordsWhateverTheRefinedTextSays() throws {
        let question = "can we move the pull request to friday"
        let them = MeetingFixture.them(0, 10, 14, question)
        // The microphone's echo, recognised as it always is, then rewritten by the second pass.
        let echo = MeetingFixture.me(0, 10.4, 14.4, question).replacingText(with: "Can we move the pull request to Friday?", by: "whisper")
        let result = echoFilter.apply(to: [them, echo], themFinalizedThrough: nil)
        #expect(result[1].disposition == .hidden)
    }

    @Test func aRefinedSegmentThatIsNotAnEchoKeepsItsRefinedText() throws {
        let mine = MeetingFixture.me(0, 10, 14, heard).replacingText(with: better, by: "whisper")
        let result = echoFilter.apply(to: [MeetingFixture.them(0, 30, 34, "something else entirely here"), mine], themFinalizedThrough: nil)
        let kept = try #require(result.last)
        #expect(kept.disposition == .kept)
        #expect(kept.segment.text == better)
        #expect(kept.segment.refinement?.original == heard)
    }

    @Test func aTrimmedSegmentKeepsTheLiveTextBecauseTheRefinedOneCannotBeCutByItsWords() throws {
        // Four words of the other side's speech come back through the microphone at the start of
        // what the user said. The filter cuts them off, by the words it has times for.
        let them = MeetingFixture.them(0, 10, 12, "the quarterly numbers look strong")
        let mixed = MeetingFixture.me(0, 10.2, 16, "the quarterly numbers look strong and I will send the report tomorrow")
            .replacingText(with: "The quarterly numbers look strong, and I will send the report tomorrow.", by: "whisper")
        let result = echoFilter.apply(to: [them, mixed], themFinalizedThrough: nil)
        let trimmed = try #require(result.last)
        #expect(trimmed.disposition == .trimmed)
        #expect(trimmed.segment.text == "and I will send the report tomorrow")
        #expect(trimmed.segment.refinement == nil)
    }

    @Test func withoutWordTimesTheEchoFilterReadsTheLiveText() {
        let them = MeetingFixture.them(0, 10, 14, "can we move the pull request to friday", timed: false)
        let echo = MeetingFixture.me(0, 10.4, 14.4, "can we move the pull request to friday", timed: false)
            .replacingText(with: "Totally different words from the second pass", by: "whisper")
        #expect(echoFilter.apply(to: [them, echo], themFinalizedThrough: nil)[1].disposition == .hidden)
    }

    // MARK: The meeting's document

    @Test func theCountersSayHowManySegmentsWereRewritten() {
        let segments = [
            MeetingFixture.me(0, 1, 2, "um"),
            MeetingFixture.me(1, 3, 4, heard).replacingText(with: better, by: "whisper"),
            MeetingFixture.me(2, 5, 6, heard).replacingText(with: better, by: "whisper")
        ]
        let stats = MeetingTranscriptStats(visibleIn: MeetingFixture.kept(segments), durationSeconds: 6)
        #expect(stats.segments == 3)
        #expect(stats.refinedSegments == 2)
        #expect(stats.refinedBy == "whisper")
    }

    @Test func aHiddenSegmentIsNotCountedAsRewritten() {
        let hidden = MeetingFixture.me(0, 1, 2, heard).replacingText(with: better, by: "whisper")
        let stats = MeetingTranscriptStats(
            visibleIn: [FilteredSegment(segment: hidden, disposition: .hidden)], durationSeconds: 2
        )
        #expect(stats.refinedSegments == 0)
        #expect(stats.refinedBy == nil)
    }

    @Test func aTranscriptWithoutASecondPassSaysSo() {
        let stats = MeetingTranscriptStats(visibleIn: MeetingFixture.kept([MeetingFixture.me(0, 1, 2, "oi")]), durationSeconds: 2)
        #expect(stats.refinedSegments == 0)
        #expect(stats.refinedBy == nil)
    }

    @Test func theDetailViewSaysQuietlyWhoImprovedTheTranscriptAndOnlyWhenSomeoneDid() {
        let plain = MeetingTranscriptStats(segments: 10, words: 100, durationSeconds: 60)
        #expect(TranscriptEngineNote.text(for: plain) == nil)

        let improved = MeetingTranscriptStats(segments: 10, words: 100, durationSeconds: 60, refinedSegments: 7, refinedBy: "whisper")
        #expect(TranscriptEngineNote.text(for: improved) == "Improved with Whisper")
        #expect(TranscriptEngineNote.help(for: improved).contains("7 lines"))
        #expect(TranscriptEngineNote.help(for: improved).contains("Apple's own wording stays in the meeting's journal"))

        let one = MeetingTranscriptStats(segments: 1, refinedSegments: 1, refinedBy: "whisper")
        #expect(TranscriptEngineNote.help(for: one).contains("1 line "))
        #expect(TranscriptEngineNote.text(for: MeetingTranscriptStats(segments: 1, refinedSegments: 1, refinedBy: "other"))
            == "Improved with Other")
    }

    @Test func aMeetingDocumentFromBeforeReadsAsHavingNoSecondPass() throws {
        let json = #"{"segments":4,"words":120,"durationSeconds":300}"#
        let stats = try JSONDecoder().decode(MeetingTranscriptStats.self, from: Data(json.utf8))
        #expect(stats.segments == 4)
        #expect(stats.refinedSegments == 0)
        #expect(stats.refinedBy == nil)
    }

    @Test func theCountersOfAMeetingRoundTrip() throws {
        let stats = MeetingTranscriptStats(segments: 4, words: 100, durationSeconds: 60, refinedSegments: 3, refinedBy: "whisper")
        let data = try JSONEncoder().encode(stats)
        #expect(try JSONDecoder().decode(MeetingTranscriptStats.self, from: data) == stats)
    }

    // MARK: The transcript the person reads

    @Test func theTranscriptShowsTheRefinedText() {
        let segment = MeetingFixture.me(0, 1, 4, heard).replacingText(with: better, by: "whisper")
        let turns = TranscriptAssembler.turns(from: MeetingFixture.kept([segment]))
        #expect(turns.map(\.text) == [better])
        #expect(turns.first?.segmentIDs == ["me-0"])
        // The same line, before the rewrite, has the same identity: the panel changes it in place.
        let before = TranscriptAssembler.turns(from: MeetingFixture.kept([MeetingFixture.me(0, 1, 4, heard)]))
        #expect(before.first?.id == turns.first?.id)
        #expect(before.first?.start == turns.first?.start)
        #expect(before.first?.end == turns.first?.end)
    }

    @Test func aRewriteDoesNotMoveOrRegroupTheTurns() {
        let plain = [
            MeetingFixture.them(0, 1, 3, "first part here"),
            MeetingFixture.them(1, 4, 6, "second part here"),
            MeetingFixture.me(0, 8, 9, "ok")
        ]
        let rewritten = plain.map { $0.replacingText(with: $0.text.uppercased() + " now.", by: "whisper") }
        let before = TranscriptAssembler.turns(from: MeetingFixture.kept(plain))
        let after = TranscriptAssembler.turns(from: MeetingFixture.kept(rewritten))
        #expect(before.map(\.id) == after.map(\.id))
        #expect(before.map(\.segmentIDs) == after.map(\.segmentIDs))
        #expect(before.map(\.start) == after.map(\.start))
    }
}
