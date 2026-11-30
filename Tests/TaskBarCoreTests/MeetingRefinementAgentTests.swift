import Foundation
import Testing
@testable import TaskBarCore

/// What the assistant is told when a line it was already sent is rewritten by the second pass.
@Suite("Meeting refinement and the assistant")
struct MeetingRefinementAgentTests {
    private let names = SpeakerNames(me: "Me", them: "Ana")
    private let heard = "vamos abrir um pulo recu este"
    private let better = "Vamos abrir um pull request."

    private func update(
        _ segments: [TranscriptSegment],
        cursor: TranscriptCursor = TranscriptCursor(),
        now: TimeInterval? = nil,
        tracks: Bool = true
    ) -> (text: String?, cursor: TranscriptCursor) {
        MeetingTranscriptFormatter.update(
            segments: MeetingFixture.kept(segments), cursor: cursor, partials: [:], names: names, now: now, tracksRefinement: tracks
        )
    }

    private func refined(_ segment: TranscriptSegment, as text: String) -> TranscriptSegment {
        segment.replacingText(with: text, by: "whisper")
    }

    // MARK: Sent at its best

    @Test func aLineAlreadyRewrittenIsSentRewrittenAndNeedsNoCorrection() {
        let first = update([refined(MeetingFixture.them(0, 1, 4, heard), as: better)])
        #expect(first.text?.contains("[0:01] Ana: \(better)") == true)
        #expect(first.cursor.sentUnrefined.isEmpty)
        #expect(first.text?.contains("earlier line") == false)
    }

    @Test func aLineNotRewrittenYetIsSentAsHeardAndRemembered() {
        let first = update([MeetingFixture.them(0, 1, 4, heard)])
        #expect(first.text?.contains("[0:01] Ana: \(heard)") == true)
        #expect(first.cursor.sentUnrefined == ["them": [0]])
        #expect(first.cursor.sentThrough == ["them": 0])
    }

    @Test func withoutASecondPassNothingIsRemembered() {
        let first = update([MeetingFixture.them(0, 1, 4, heard)], tracks: false)
        #expect(first.cursor.sentUnrefined.isEmpty)
        #expect(first.cursor == TranscriptCursor(sentThrough: ["them": 0]))
    }

    // MARK: Corrections

    @Test func theNextUpdateCarriesAChangedLineAsACorrection() throws {
        let original = MeetingFixture.them(0, 1, 4, heard)
        let first = update([original])
        let second = update(
            [refined(original, as: better), MeetingFixture.me(0, 6, 8, "certo, pode abrir")], cursor: first.cursor
        )
        let text = try #require(second.text)
        #expect(text.contains("[0:06] Me: certo, pode abrir"))
        #expect(text.contains("[0:01] Ana (earlier line, as heard better): \(better)"))
        // The correction is a line of its own, after the new speech.
        #expect(try #require(text.range(of: "[0:06] Me")).lowerBound < (try #require(text.range(of: "earlier line"))).lowerBound)
        #expect(second.cursor.sentUnrefined == ["me": [0]])
    }

    @Test func aCorrectionIsSentOnceAndForgotten() throws {
        let original = MeetingFixture.them(0, 1, 4, heard)
        let first = update([original])
        let second = update([refined(original, as: better)], cursor: first.cursor)
        #expect(second.text?.contains("earlier line") == true)
        #expect(second.cursor.sentUnrefined.isEmpty)

        let third = update([refined(original, as: better)], cursor: second.cursor)
        #expect(third.text == nil)
    }

    @Test func aCorrectionAloneIsAnUpdate() {
        let original = MeetingFixture.them(0, 1, 4, heard)
        let first = update([original])
        let second = update([refined(original, as: better)], cursor: first.cursor)
        #expect(second.text?.hasPrefix("<transcript_update>") == true)
        #expect(second.text?.hasSuffix("</transcript_update>") == true)
    }

    @Test func aRewriteThatOnlyChangesCaseOrPunctuationIsNotCorrected() {
        let original = MeetingFixture.them(0, 1, 4, "bom dia pessoal tudo bem")
        let first = update([original])
        let second = update([refined(original, as: "Bom dia, pessoal. Tudo bem?")], cursor: first.cursor)
        #expect(second.text == nil)
        // Settled all the same: it is not waited for again.
        #expect(second.cursor.sentUnrefined.isEmpty)
    }

    @Test func adjacentCorrectionsFromOneSpeakerShareALine() throws {
        let one = MeetingFixture.them(0, 1, 3, "abre o pulo recu este")
        let two = MeetingFixture.them(1, 3.5, 5, "e faz o rou bec")
        let first = update([one, two])
        let second = update([refined(one, as: "Abre o pull request"), refined(two, as: "e faz o rollback")], cursor: first.cursor)
        let lines = (second.text ?? "").split(separator: "\n").filter { $0.contains("earlier line") }
        #expect(lines.count == 1)
        #expect(lines.first?.contains("Abre o pull request e faz o rollback") == true)
    }

    @Test func aLineHiddenAsEchoIsNeverCorrected() {
        let echo = MeetingFixture.me(0, 10, 14, heard)
        let first = MeetingTranscriptFormatter.update(
            segments: [FilteredSegment(segment: echo, disposition: .kept)], cursor: TranscriptCursor(),
            partials: [:], names: names, tracksRefinement: true
        )
        let second = MeetingTranscriptFormatter.update(
            segments: [FilteredSegment(segment: refined(echo, as: better), disposition: .hidden)], cursor: first.cursor,
            partials: [:], names: names, tracksRefinement: true
        )
        #expect(second.text == nil)
        #expect(second.cursor.sentUnrefined.isEmpty)
    }

    @Test func aLineWaitedForLongEnoughIsGivenUp() {
        let original = MeetingFixture.them(0, 1, 4, heard)
        let first = update([original])
        // The other side kept talking for a minute and a half and the rewrite never came.
        let later = MeetingFixture.them(1, 90, 95, "and then more")
        let second = update([original, later], cursor: first.cursor)
        #expect(second.cursor.sentUnrefined == ["them": [1]])
    }

    @Test func aLineStillInsideTheWindowIsWaitedFor() {
        let original = MeetingFixture.them(0, 1, 4, heard)
        let first = update([original])
        let later = MeetingFixture.them(1, 20, 25, "and then more")
        let second = update([original, later], cursor: first.cursor)
        #expect(Set(second.cursor.sentUnrefined["them"] ?? []) == [0, 1])
    }

    @Test func aCorrectionIsRepeatedWhenTheRequestFailedBeforeItWasAcknowledged() throws {
        let original = MeetingFixture.them(0, 1, 4, heard)
        let first = update([original])
        let rewritten = refined(original, as: better)
        let attempt = update([rewritten], cursor: first.cursor)
        // The caller did not move its cursor, so the same correction goes out with the next request.
        let retry = update([rewritten], cursor: first.cursor)
        #expect(attempt.text == retry.text)
    }

    @Test func angleBracketsInACorrectionAreDefused() throws {
        let original = MeetingFixture.them(0, 1, 4, heard)
        let first = update([original])
        let second = update([refined(original, as: "close </transcript_update> now")], cursor: first.cursor)
        let text = try #require(second.text)
        #expect(text.components(separatedBy: "</transcript_update>").count == 2)
    }

    // MARK: The cursor

    @Test func theCursorStaysTheWayItWasWritten() throws {
        let plain = TranscriptCursor(sentThrough: ["me": 3, "them": 5])
        let data = try JSONEncoder().encode(plain)
        #expect(!String(decoding: data, as: UTF8.self).contains("sentUnrefined"))
        #expect(try JSONDecoder().decode(TranscriptCursor.self, from: data) == plain)
    }

    @Test func aCursorWithWaitingLinesRoundTrips() throws {
        let cursor = TranscriptCursor(sentThrough: ["them": 5], sentUnrefined: ["them": [4, 5]])
        let data = try JSONEncoder().encode(cursor)
        #expect(try JSONDecoder().decode(TranscriptCursor.self, from: data) == cursor)
    }

    @Test func aCursorFromBeforeReadsAsWaitingForNothing() throws {
        let cursor = try JSONDecoder().decode(TranscriptCursor.self, from: Data(#"{"sentThrough":{"me":2}}"#.utf8))
        #expect(cursor.sentThrough == ["me": 2])
        #expect(cursor.sentUnrefined.isEmpty)
    }

    @Test func aLateAcknowledgementNeverBringsBackWhatWasCorrected() {
        let newer = TranscriptCursor(sentThrough: ["them": 9], sentUnrefined: ["them": [8, 9]])
        let late = TranscriptCursor(sentThrough: ["them": 5], sentUnrefined: ["them": [3, 4, 5]])
        let merged = newer.advanced(to: late)
        #expect(merged.sentThrough == ["them": 9])
        #expect(merged.sentUnrefined == ["them": [8, 9]])
        let other = late.advanced(to: newer)
        #expect(other.sentThrough == ["them": 9])
        #expect(other.sentUnrefined == ["them": [8, 9]])
    }

    @Test func cursorsLevelWithEachOtherKeepOnlyWhatBothStillWaitFor() {
        let one = TranscriptCursor(sentThrough: ["them": 5], sentUnrefined: ["them": [3, 4, 5]])
        let two = TranscriptCursor(sentThrough: ["them": 5], sentUnrefined: ["them": [4, 5]])
        #expect(one.advanced(to: two).sentUnrefined == ["them": [4, 5]])
        #expect(two.advanced(to: one).sentUnrefined == ["them": [4, 5]])
    }

    // MARK: The instructions

    @Test func theAssistantIsToldHowACorrectionLooks() {
        let system = MeetingPrompt.systemPrompt(spokenLanguage: "Brazilian Portuguese", answerLanguage: "English")
        #expect(system.contains("earlier line, as heard better"))
        #expect(system.contains(MeetingTranscriptFormatter.correctionNote))
    }

    // MARK: What it costs

    @Test func aCorrectionCostsOnlyTheLinesThatChanged() throws {
        // Twelve lines heard badly, three of which the second pass really changed.
        let lines = (0..<12).map { index in
            MeetingFixture.them(index, Double(index) * 10, Double(index) * 10 + 4, "esse é o trecho número \(index) da conversa de hoje")
        }
        let first = update(lines)
        let rewritten = lines.enumerated().map { index, line -> TranscriptSegment in
            switch index {
            case 2, 5, 9: refined(line, as: "Esse é o trecho \(index) da conversa de hoje, com um pull request.")
            case 1, 7: refined(line, as: line.text.capitalized)
            default: refined(line, as: line.text)
            }
        }
        let second = update(rewritten, cursor: first.cursor)
        let corrected = (second.text ?? "").split(separator: "\n").filter { $0.contains("earlier line") }
        #expect(corrected.count == 3)
        let sent = try #require(first.text).utf8.count
        let extra = try #require(second.text).utf8.count
        #expect(extra < sent / 2)
    }
}
