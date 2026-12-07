import Foundation
import Testing
@testable import TaskBarCore

@Suite("Settling the other side while it is quiet")
struct ThemSettlingTests {
    private let filter = EchoFilter()
    private let question = "so what do you think about the new pricing plan"

    @Test func aQuietOtherSideIsSettledUpToAShortWhileAgo() {
        let through = ThemSettling.finalizedThrough(reported: 3, hasUnfinishedText: false, now: 20)
        #expect(through == 20 - ThemSettling.quietMargin)
    }

    @Test func unfinishedWordsMeanNothingIsAssumed() {
        #expect(ThemSettling.finalizedThrough(reported: 3, hasUnfinishedText: true, now: 20) == 3)
    }

    @Test func whatTheRecogniserReportedIsNeverTakenBack() {
        #expect(ThemSettling.finalizedThrough(reported: 19.5, hasUnfinishedText: false, now: 20) == 19.5)
        #expect(ThemSettling.finalizedThrough(reported: 19.5, hasUnfinishedText: true, now: 20) == 19.5)
    }

    /// What the assistant would be sent at `now`, given what the recogniser has delivered by then.
    private func sentToTheAssistant(
        _ segments: [TranscriptSegment], reported: TimeInterval, unfinished: Bool, now: TimeInterval
    ) -> [FilteredSegment] {
        let settled = ThemSettling.finalizedThrough(reported: reported, hasUnfinishedText: unfinished, now: now)
        return filter.apply(to: segments, themFinalizedThrough: settled)
    }

    @Test func theUsersLastWordsReachTheAssistantWhileTheOtherSideJustListens() throws {
        let mine = MeetingFixture.me(0, 5, 11, "I will send the contract tomorrow morning")
        // Nobody on the other side says anything, so the recogniser reports nothing past zero.
        let early = sentToTheAssistant([mine], reported: 0, unfinished: false, now: 12)
        #expect(try #require(early.first).disposition == .pending)

        let later = sentToTheAssistant([mine], reported: 0, unfinished: false, now: 17)
        #expect(try #require(later.first).disposition == .kept)

        let update = MeetingTranscriptFormatter.update(segments: later, cursor: TranscriptCursor(), partials: [:], names: SpeakerNames())
        #expect(update.text?.contains("I will send the contract tomorrow morning") == true)
    }

    @Test func aLineIsReleasedSettleMarginPlusQuietMarginAfterItEnds() throws {
        let mine = MeetingFixture.me(0, 5, 11, "I will send the contract tomorrow morning")
        let release = 11 + filter.options.settleMargin + ThemSettling.quietMargin
        let before = sentToTheAssistant([mine], reported: 0, unfinished: false, now: release - 0.1)
        let after = sentToTheAssistant([mine], reported: 0, unfinished: false, now: release)
        #expect(try #require(before.first).disposition == .pending)
        #expect(try #require(after.first).disposition == .kept)
    }

    @Test func whileTheOtherSideHasUnfinishedWordsAMeLineStaysHeldNoMatterHowLong() throws {
        let mine = MeetingFixture.me(0, 5, 11, "I will send the contract tomorrow morning")
        let result = sentToTheAssistant([mine], reported: 0, unfinished: true, now: 120)
        #expect(try #require(result.first).disposition == .pending)
    }

    // MARK: A loudspeaker echo still cannot get through

    @Test func anEchoWhoseSourceLineArrivesLateIsHiddenAndNeverSentToTheAssistant() throws {
        // The other side says the question at 10 to 14 s. Its echo is heard on the microphone and
        // recognised first; the recogniser takes until 17 s to finalize what Them said.
        let themLine = MeetingFixture.them(0, 10, 14, question)
        let echo = MeetingFixture.me(0, 10.4, 14.4, question)
        var cursor = TranscriptCursor()
        var sent = ""

        for step in 0...40 {
            let now = 12.0 + Double(step) * 0.5
            let themHasArrived = now >= 17
            // Until it has, its words are on screen as unfinished text, which is what holds the echo.
            let unfinished = now >= 11.2 && !themHasArrived
            let segments = themHasArrived ? [themLine, echo] : [echo]
            let filtered = sentToTheAssistant(segments, reported: themHasArrived ? 14.5 : 0, unfinished: unfinished, now: now)
            let update = MeetingTranscriptFormatter.update(segments: filtered, cursor: cursor, partials: [:], names: SpeakerNames())
            cursor = update.cursor
            sent += update.text ?? ""
        }

        #expect(sent.contains("Them:"))
        #expect(!sent.contains("Me:"))
    }

    @Test func anEchoIsHeldTheWholeTimeTheOtherSidesWordsAreStillBeingRecognised() throws {
        let echo = MeetingFixture.me(0, 10.4, 14.4, question)
        for now in stride(from: 11.0, through: 60.0, by: 1.0) {
            let result = sentToTheAssistant([echo], reported: 0, unfinished: true, now: now)
            #expect(try #require(result.first).disposition == .pending, "at \(now) s")
        }
    }

    @Test func theUsersWordsFromBeforeTheOtherSideSpokeAreNotHeldByWhatIsSaidAfter() throws {
        // Settled while Them was quiet. The other side then starts to speak, which has no bearing on
        // a line that ended seconds earlier, and it must not be taken back.
        let mine = MeetingFixture.me(0, 5, 11, "I will send the contract tomorrow morning")
        var through = ThemSettling.finalizedThrough(reported: 0, hasUnfinishedText: false, now: 17)
        let settled = filter.apply(to: [mine], themFinalizedThrough: through)
        #expect(try #require(settled.first).disposition == .kept)

        // The caller keeps the high-water mark, as the recorder does.
        through = max(through, ThemSettling.finalizedThrough(reported: 0, hasUnfinishedText: true, now: 18))
        let after = filter.apply(to: [mine], themFinalizedThrough: through)
        #expect(try #require(after.first).disposition == .kept)
    }
}
