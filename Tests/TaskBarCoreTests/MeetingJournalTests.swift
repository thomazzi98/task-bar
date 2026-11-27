import Foundation
import Testing
@testable import TaskBarCore

@Suite("Meeting models")
struct MeetingModelsTests {
    @Test func languagesDescribeThemselves() {
        #expect(MeetingLanguage.portugueseBrazil.rawValue == "pt-BR")
        #expect(MeetingLanguage.portugueseBrazil.displayName == "Português (Brasil)")
        #expect(MeetingLanguage.portugueseBrazil.shortLabel == "PT")
        #expect(MeetingLanguage.portugueseBrazil.englishName == "Brazilian Portuguese")
        #expect(MeetingLanguage.englishUS.displayName == "English (US)")
        #expect(MeetingLanguage.englishUS.shortLabel == "EN")
        #expect(MeetingLanguage.englishUS.englishName == "English")
        #expect(MeetingLanguage.englishUS.locale.identifier == "en-US")
    }

    @Test func aSegmentIdCombinesSpeakerAndSequence() {
        #expect(MeetingFixture.them(7, 0, 1, "hi").id == "them-7")
        #expect(MeetingFixture.me(0, 0, 1, "hi").id == "me-0")
    }

    @Test func wordsEncodeAsCompactArrays() throws {
        let word = TimedWord(start: 3.21, end: 3.6, text: "Bom")
        let data = try JSONEncoder().encode(word)
        #expect(String(decoding: data, as: UTF8.self) == #"[3.21,3.6,"Bom"]"#)
        #expect(try JSONDecoder().decode(TimedWord.self, from: data) == word)
    }

    @Test func aSegmentRoundTripsThroughJSON() throws {
        let segment = TranscriptSegment(
            speaker: .them, sequence: 4, start: 1.5, end: 3.25, text: "Olá, tudo bem?",
            language: .portugueseBrazil,
            words: [TimedWord(start: 1.5, end: 2, text: "Olá,"), TimedWord(start: 2, end: 3.25, text: "tudo bem?")]
        )
        let data = try JSONEncoder().encode(segment)
        #expect(try JSONDecoder().decode(TranscriptSegment.self, from: data) == segment)
    }

    @Test func speakerNamesDefaultToMeAndThem() {
        let names = SpeakerNames()
        #expect(names.name(for: .me) == "Me")
        #expect(names.name(for: .them) == "Them")
        #expect(SpeakerNames(me: "Rafael", them: "Ana").name(for: .them) == "Ana")
    }
}

@Suite("Meeting journal")
struct MeetingJournalTests {
    private func journalURL(_ temp: TemporaryDirectory) -> URL {
        temp.url.appendingPathComponent("meeting/.taskbar/segments.jsonl")
    }

    private func newlineCount(in url: URL) throws -> Int {
        try Data(contentsOf: url).filter { $0 == UInt8(ascii: "\n") }.count
    }

    @Test func roundTripsEveryKindOfEvent() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = journalURL(temp)

        let segment = TranscriptSegment(
            speaker: .them, sequence: 0, start: 3.21, end: 7.94, text: "Bom dia a todos",
            language: .portugueseBrazil,
            words: [TimedWord(start: 3.21, end: 3.6, text: "Bom"), TimedWord(start: 3.6, end: 3.9, text: "dia")]
        )
        let markers = [
            MeetingMarker(at: 10, kind: .language, speaker: .them, language: .englishUS),
            MeetingMarker(at: 11, kind: .restart, speaker: .me),
            MeetingMarker(at: 12, kind: .paused),
            MeetingMarker(at: 13, kind: .resumed),
            MeetingMarker(at: 14, kind: .microphoneMuted),
            MeetingMarker(at: 15, kind: .microphoneUnmuted),
            MeetingMarker(at: 16, kind: .dropped, speaker: .them, seconds: 4.5),
            MeetingMarker(at: 17, kind: .note, text: "Screenshot sent")
        ]

        let writer = try MeetingJournalWriter(url: url)
        try writer.append(.started(MeetingFixture.header))
        try writer.append(.segment(segment))
        for marker in markers { try writer.append(.marker(marker)) }
        try writer.append(.ended(at: 3605.2, reason: "user"))
        writer.close()

        let journal = try MeetingJournalReader.read(at: url)
        #expect(journal.header == MeetingFixture.header)
        #expect(journal.segments == [segment])
        #expect(journal.markers == markers)
        #expect(journal.end == MeetingJournal.End(at: 3605.2, reason: "user"))
        #expect(journal.discardedLines == 0)
        #expect(!journal.isInterrupted)
        #expect(journal.duration == 3605.2)
    }

    @Test func writesTheDocumentedLineShape() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = journalURL(temp)
        let writer = try MeetingJournalWriter(url: url)
        try writer.append(.started(MeetingFixture.header))
        try writer.append(.segment(MeetingFixture.segment(.them, 0, 3.21, 3.9, "Bom dia", language: .portugueseBrazil)))
        try writer.append(.marker(MeetingMarker(at: 612, kind: .language, speaker: .them, language: .englishUS)))
        try writer.append(.ended(at: 3605.2, reason: "user"))
        writer.close()

        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(lines.count == 4)
        let start = try #require(try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
        #expect(start["type"] as? String == "start")
        #expect(start["v"] as? Int == 1)
        #expect(start["startedAt"] as? String == "2026-11-18T11:06:40Z")
        #expect(start["languages"] as? [String: String] == ["me": "pt-BR", "them": "en-US"])
        let segment = try #require(try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any])
        #expect(segment["type"] as? String == "segment")
        #expect(segment["speaker"] as? String == "them")
        #expect(segment["n"] as? Int == 0)
        #expect(segment["language"] as? String == "pt-BR")
        #expect(lines[1].contains(#""words":[[3.21,3.555,"Bom"],[3.555,3.9,"dia"]]"#))
        #expect(lines[2].contains(#""kind":"language""#))
        #expect(lines[3].contains(#""reason":"user""#))
    }

    @Test func timesAreStoredToTheMillisecond() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = journalURL(temp)
        let writer = try MeetingJournalWriter(url: url)
        let noisy = TranscriptSegment(
            speaker: .me, sequence: 0, start: 1.0000000001, end: 3.5549999999999997, text: "x",
            words: [TimedWord(start: 1.0000000001, end: 3.5549999999999997, text: "x")]
        )
        try writer.append(.segment(noisy))
        writer.close()

        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("9999999"))
        let segment = try #require(try MeetingJournalReader.read(at: url).segments.first)
        #expect(segment.start == 1)
        #expect(segment.end == 3.555)
        #expect(segment.words == [TimedWord(start: 1, end: 3.555, text: "x")])
    }

    @Test func textWithNewlinesQuotesAndEmojiSurvivesOnOneLine() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = journalURL(temp)
        let nasty = "She said \"stop\"\nthen <b>left</b> \\ with a 👩🏽‍💻 and a\ttab\r\nand \u{2028} separators /slashes/ \u{0}end"
        let segment = MeetingFixture.segment(.them, 0, 0, 5, nasty, timed: false)
        let note = MeetingMarker(at: 3, kind: .note, text: "line one\nline two \"quoted\" 🎉")

        let writer = try MeetingJournalWriter(url: url)
        try writer.append(.segment(segment))
        try writer.append(.marker(note))
        writer.close()

        // Exactly one newline per event: the text's own line breaks are escaped.
        #expect(try newlineCount(in: url) == 2)
        let journal = try MeetingJournalReader.read(at: url)
        #expect(journal.segments.first?.text == nasty)
        #expect(journal.markers.first?.text == note.text)
        #expect(journal.discardedLines == 0)
    }

    @Test func reopeningAJournalAppendsAfterWhatIsThere() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = journalURL(temp)

        let first = try MeetingJournalWriter(url: url)
        try first.append(.started(MeetingFixture.header))
        try first.append(.segment(MeetingFixture.me(0, 1, 2, "one")))
        first.close()

        let second = try MeetingJournalWriter(url: url)
        try second.append(.segment(MeetingFixture.me(1, 3, 4, "two")))
        second.synchronize()
        second.close()

        let journal = try MeetingJournalReader.read(at: url)
        #expect(journal.header == MeetingFixture.header)
        #expect(journal.segments.map(\.text) == ["one", "two"])
        #expect(journal.discardedLines == 0)
    }

    @Test func createsFoldersAndAPrivateFile() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = temp.url.appendingPathComponent("a/b/c/segments.jsonl")
        let writer = try MeetingJournalWriter(url: url)
        writer.close()

        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        #expect(try Data(contentsOf: url).isEmpty)
    }

    @Test func aClosedWriterRefusesEventsInsteadOfWritingToAStrayDescriptor() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let writer = try MeetingJournalWriter(url: journalURL(temp))
        writer.close()
        writer.close()
        writer.synchronize()
        #expect(throws: MeetingJournalError.closed) {
            try writer.append(.ended(at: 1, reason: "user"))
        }
    }

    @Test func aTornLastLineIsDroppedWithoutBeingCounted() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = journalURL(temp)
        let writer = try MeetingJournalWriter(url: url)
        try writer.append(.segment(MeetingFixture.me(0, 1, 2, "complete")))
        writer.close()

        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"type":"segment","speaker":"me","n":1,"sta"#.utf8))
        try handle.close()

        let journal = try MeetingJournalReader.read(at: url)
        #expect(journal.segments.map(\.text) == ["complete"])
        #expect(journal.discardedLines == 0)
    }

    @Test func appendingAfterATornLineKeepsTheNewEventReadable() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = journalURL(temp)
        let writer = try MeetingJournalWriter(url: url)
        try writer.append(.segment(MeetingFixture.me(0, 1, 2, "complete")))
        writer.close()
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"type":"segment","spe"#.utf8))
        try handle.close()

        let reopened = try MeetingJournalWriter(url: url)
        try reopened.append(.segment(MeetingFixture.me(1, 3, 4, "after the crash")))
        reopened.close()

        // The torn fragment is now in the middle, so it counts; the new event is intact.
        let journal = try MeetingJournalReader.read(at: url)
        #expect(journal.segments.map(\.text) == ["complete", "after the crash"])
        #expect(journal.discardedLines == 1)
    }

    @Test func anUnreadableLineInTheMiddleIsSkippedAndCounted() {
        let text = """
        {"type":"segment","speaker":"me","n":0,"start":1,"end":2,"language":"en-US","text":"first"}
        this is not json
        {"type":"segment","speaker":"me","n":1}
        {"type":"segment","speaker":"me","n":2,"start":5,"end":6,"language":"en-US","text":"third"}
        """
        let journal = MeetingJournalReader.parse(Data(text.utf8))
        #expect(journal.segments.map(\.text) == ["first", "third"])
        // The garbage line and the segment missing its fields.
        #expect(journal.discardedLines == 2)
    }

    @Test func unknownTypesAreSkippedWithoutBeingCounted() {
        let text = """
        {"type":"start","v":1,"id":"11111111-2222-3333-4444-555555555555","startedAt":"2026-11-27T17:30:00Z","languages":{"me":"pt-BR"}}
        {"type":"hologram","at":3}
        {"type":"segment","speaker":"them","n":0,"start":1,"end":2,"language":"en-US","text":"hello","extra":true}
        {"type":"hologram"}
        """
        let journal = MeetingJournalReader.parse(Data(text.utf8))
        #expect(journal.header != nil)
        #expect(journal.segments.count == 1)
        #expect(journal.discardedLines == 0)
    }

    @Test func anUnknownMarkerKindDecodesAsUnknown() {
        let text = #"{"type":"marker","at":42,"kind":"teleported","speaker":"them"}"#
        let journal = MeetingJournalReader.parse(Data(text.utf8))
        #expect(journal.markers == [MeetingMarker(at: 42, kind: .unknown, speaker: .them)])
    }

    @Test func aJournalWithoutAnEndIsInterruptedAndMeasuredByItsLastEvent() {
        let text = """
        {"type":"segment","speaker":"me","n":0,"start":1,"end":92.5,"language":"en-US","text":"long"}
        {"type":"marker","at":60,"kind":"paused"}
        """
        let journal = MeetingJournalReader.parse(Data(text.utf8))
        #expect(journal.isInterrupted)
        #expect(journal.end == nil)
        #expect(journal.duration == 92.5)
    }

    @Test func anUnknownLanguageFallsBackToTheMeetingsOwn() {
        let text = """
        {"type":"start","v":1,"id":"11111111-2222-3333-4444-555555555555","startedAt":"2026-11-27T17:30:00Z","languages":{"me":"pt-BR","them":"en-US"}}
        {"type":"segment","speaker":"me","n":0,"start":1,"end":2,"language":"xx-XX","text":"oi"}
        {"type":"segment","speaker":"them","n":0,"start":1,"end":2,"text":"hi"}
        """
        let journal = MeetingJournalReader.parse(Data(text.utf8))
        #expect(journal.segments.map(\.language) == [.portugueseBrazil, .englishUS])
    }

    @Test func aMissingFileThrowsButAnEmptyOneReadsAsEmpty() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        #expect(throws: (any Error).self) {
            try MeetingJournalReader.read(at: temp.url.appendingPathComponent("nope.jsonl"))
        }
        let journal = MeetingJournalReader.parse(Data())
        #expect(journal.header == nil)
        #expect(journal.segments.isEmpty)
        #expect(journal.isInterrupted)
        #expect(journal.duration == 0)
    }

    @Test func blankLinesAndWindowsLineEndingsAreTolerated() {
        let text = "\n\r\n{\"type\":\"end\",\"at\":9,\"reason\":\"user\"}\r\n   \n"
        let journal = MeetingJournalReader.parse(Data(text.utf8))
        #expect(journal.end == MeetingJournal.End(at: 9, reason: "user"))
        #expect(journal.discardedLines == 0)
    }
}
