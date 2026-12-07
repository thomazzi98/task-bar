import Foundation
import Testing
@testable import TaskBarCore

@Suite("Echo filter")
struct EchoFilterTests {
    private let filter = EchoFilter()
    private let question = "so what do you think about the new pricing plan"

    /// Words spaced `step` seconds apart, starting at `start`, the way a recogniser times them.
    private func timedWords(_ text: String, from start: TimeInterval, step: TimeInterval = 0.4) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { index, piece in
            TimedWord(start: start + step * Double(index), end: start + step * Double(index + 1), text: String(piece))
        }
    }

    /// A segment built from explicit word times, so a test controls exactly where each word falls.
    private func segment(_ speaker: MeetingSpeaker, _ sequence: Int, words: [TimedWord]) -> TranscriptSegment {
        TranscriptSegment(
            speaker: speaker, sequence: sequence,
            start: words.first?.start ?? 0, end: words.last?.end ?? 0,
            text: words.map(\.text).joined(separator: " "), words: words
        )
    }

    private func disposition(of id: String, in results: [FilteredSegment]) throws -> FilteredSegment.Disposition {
        try #require(results.first { $0.segment.id == id }).disposition
    }

    // MARK: Hidden

    @Test func anExactEchoIsHidden() throws {
        let results = filter.apply(
            to: [MeetingFixture.them(0, 10, 14, question), MeetingFixture.me(0, 10.4, 14.4, question)],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .hidden)
    }

    @Test func aNoisyEchoWithAFewMisrecognisedWordsIsHidden() throws {
        let noisy = "so what did you think about the new price plan"
        let results = filter.apply(
            to: [MeetingFixture.them(0, 10, 14, question), MeetingFixture.me(0, 10.4, 14.4, noisy)],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .hidden)
    }

    @Test func anEchoThatLostMostOfItsWordsIsNotHidden() throws {
        // 2 of 10 words recognised: not enough to call it an echo.
        let garbled = "so what did yew thank abut thee nu price plan"
        let results = filter.apply(
            to: [MeetingFixture.them(0, 10, 14, question), MeetingFixture.me(0, 10.4, 14.4, garbled)],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .kept)
    }

    @Test func theSameWordsThirtySecondsLaterAreKept() throws {
        let results = filter.apply(
            to: [MeetingFixture.them(0, 10, 14, question), MeetingFixture.me(0, 44.4, 48.4, question)],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .kept)
        #expect(results[1].segment.text == question)
    }

    @Test func unrelatedSpeechOverlappingInTimeIsKept() throws {
        let reply = "I will send the contract tomorrow morning"
        let results = filter.apply(
            to: [MeetingFixture.them(0, 10, 14, question), MeetingFixture.me(0, 10.2, 13, reply)],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .kept)
    }

    @Test func aMeSegmentWithNoThemSpeechNearItIsKept() throws {
        let results = filter.apply(to: [MeetingFixture.me(0, 10, 14, question)], themFinalizedThrough: nil)
        #expect(try disposition(of: "me-0", in: results) == .kept)
    }

    // MARK: Trimmed

    @Test func anEchoFollowedByARealReplyIsTrimmedAndTheReplyKept() throws {
        let them = MeetingFixture.them(0, 10, 14, question)
        let me = segment(.me, 0, words: timedWords(question + " Yes that sounds fair to me", from: 10.4))
        let results = filter.apply(to: [them, me], themFinalizedThrough: nil)

        let result = try #require(results.first { $0.segment.id == "me-0" })
        #expect(result.disposition == .trimmed)
        #expect(result.segment.text == "Yes that sounds fair to me")
        #expect(result.segment.words.map(\.text) == ["Yes", "that", "sounds", "fair", "to", "me"])
        // Times follow the kept words: the reply starts where "Yes" starts.
        #expect(abs(result.segment.start - 14.4) < 1e-9)
        #expect(abs(result.segment.end - 16.8) < 1e-9)
        #expect(result.segment.id == "me-0")
    }

    @Test func aReplyFollowedByAnEchoIsTrimmedAndTheReplyKept() throws {
        let reply = "Yes I agree with that completely"
        let replyWords = timedWords(reply, from: 17.9)
        let echoStart = replyWords.last?.end ?? 0
        let me = segment(.me, 0, words: replyWords + timedWords(question, from: echoStart))
        let them = MeetingFixture.them(0, echoStart - 0.4, echoStart + 3.6, question)

        let results = filter.apply(to: [me, them], themFinalizedThrough: nil)
        let result = try #require(results.first { $0.segment.id == "me-0" })
        #expect(result.disposition == .trimmed)
        #expect(result.segment.text == reply)
        #expect(abs(result.segment.start - 17.9) < 1e-9)
        #expect(abs(result.segment.end - echoStart) < 1e-9)
    }

    @Test func anEchoOnBothSidesOfARealReplyIsCutOffBothEnds() throws {
        let first = "so what do you think about the new pricing plan"
        let second = "and when can we sign the contract this week"
        let reply = "Honestly I need to check with finance before answering"
        let replyWords = timedWords(reply, from: 14.4)
        let me = segment(.me, 0, words:
            timedWords(first, from: 10.4) + replyWords + timedWords(second, from: replyWords.last?.end ?? 0))
        let results = filter.apply(
            to: [
                MeetingFixture.them(0, 10, 14, first),
                MeetingFixture.them(1, (replyWords.last?.end ?? 0) - 0.4, (replyWords.last?.end ?? 0) + 3.2, second),
                me
            ],
            themFinalizedThrough: nil
        )
        let result = try #require(results.first { $0.segment.id == "me-0" })
        #expect(result.disposition == .trimmed)
        #expect(result.segment.text == reply)
    }

    @Test func trimmingWorksWithoutPerWordTimes() throws {
        let them = MeetingFixture.them(0, 10, 14, question, timed: false)
        let me = MeetingFixture.me(0, 10.4, 17.0, question + " yes that sounds fair to me", timed: false)
        let results = filter.apply(to: [them, me], themFinalizedThrough: nil)

        let result = try #require(results.first { $0.segment.id == "me-0" })
        #expect(result.disposition == .trimmed)
        #expect(result.segment.text == "yes that sounds fair to me")
        #expect(result.segment.words.isEmpty)
        // 16 words spread over 6.6 s: the reply starts at the eleventh.
        #expect(abs(result.segment.start - (10.4 + 6.6 / 16 * 10)) < 1e-9)
        #expect(abs(result.segment.end - 17.0) < 1e-9)
    }

    @Test func aShortEchoInsideALongMonologueIsNotTrimmed() throws {
        // Only three matching words: under the four needed to cut anything off.
        let me = segment(.me, 0, words: timedWords("so what do and then I went home early because it rained", from: 10.4))
        let results = filter.apply(
            to: [MeetingFixture.them(0, 10, 14, question), me],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .kept)
    }

    // MARK: Very short segments

    @Test func oneWordInsideTheStrictWindowIsHidden() throws {
        let results = filter.apply(
            to: [MeetingFixture.them(0, 11.9, 12.1, "yes"), MeetingFixture.me(0, 12.2, 12.5, "Yes.")],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .hidden)
    }

    @Test func oneWordOutsideTheStrictWindowButInsideTheLooseOneIsKept() throws {
        // 1.7 s after: fine for a long segment, too loose to hide a single common word.
        let results = filter.apply(
            to: [MeetingFixture.them(0, 10.5, 10.7, "yes"), MeetingFixture.me(0, 12.2, 12.5, "Yes.")],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .kept)
    }

    @Test func oneWordThatIsNotWhatThemSaidIsKept() throws {
        let results = filter.apply(
            to: [MeetingFixture.them(0, 11.9, 12.1, "yes"), MeetingFixture.me(0, 12.2, 12.5, "No.")],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .kept)
    }

    @Test func twoWordsThatBothMatchAreHidden() throws {
        let results = filter.apply(
            to: [MeetingFixture.them(0, 5.0, 5.8, "thank you"), MeetingFixture.me(0, 5.3, 6.1, "Thank you.")],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .hidden)
    }

    @Test func twoWordsWhereOnlyOneMatchesAreKept() throws {
        let results = filter.apply(
            to: [MeetingFixture.them(0, 5.0, 5.8, "thank you"), MeetingFixture.me(0, 5.3, 6.1, "Thank goodness")],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .kept)
    }

    @Test func twoWordsThatMatchOnlyOnTheLooseWindowAreKept() throws {
        let them = MeetingFixture.them(0, 5.0, 5.8, "thank you")
        let me = segment(.me, 0, words: [
            TimedWord(start: 5.3, end: 5.6, text: "Thank"),
            TimedWord(start: 7.3, end: 7.6, text: "you")   // 1.9 s after "you": outside 1.5
        ])
        let results = filter.apply(to: [them, me], themFinalizedThrough: nil)
        #expect(try disposition(of: "me-0", in: results) == .kept)
    }

    // MARK: Spelling

    @Test func diacriticsCaseAndPunctuationDoNotPreventAMatch() throws {
        let them = MeetingFixture.segment(.them, 0, 10, 13, "Não, sei se isso funciona. São Paulo!", language: .portugueseBrazil)
        let me = MeetingFixture.segment(.me, 0, 10.3, 13.3, "nao sei se ISSO funciona sao paulo", language: .portugueseBrazil)
        let results = filter.apply(to: [them, me], themFinalizedThrough: nil)
        #expect(try disposition(of: "me-0", in: results) == .hidden)
    }

    @Test func theComparisonWorksTheOtherWayRound() throws {
        let them = MeetingFixture.them(0, 10, 12, "nao sei se funciona")
        let me = MeetingFixture.me(0, 10.3, 12.3, "Não, sei se funciona!")
        let results = filter.apply(to: [them, me], themFinalizedThrough: nil)
        #expect(try disposition(of: "me-0", in: results) == .hidden)
    }

    @Test func apostrophesAreDroppedSoContractionsAgree() {
        #expect(EchoFilter.normalizedWords(in: "Don’t") == ["dont"])
        #expect(EchoFilter.normalizedWords(in: "don't") == ["dont"])
        #expect(EchoFilter.normalizedWords(in: "Ação, já!") == ["acao", "ja"])
        #expect(EchoFilter.normalizedWords(in: "state-of-the-art 3.5%") == ["state", "of", "the", "art", "3", "5"])
        #expect(EchoFilter.normalizedWords(in: "... — ?!").isEmpty)
    }

    @Test func segmentsWithNoWordsAtAllAreKept() throws {
        let results = filter.apply(
            to: [MeetingFixture.them(0, 10, 12, "hello there"), MeetingFixture.me(0, 10, 12, "..."), MeetingFixture.me(1, 12, 13, "")],
            themFinalizedThrough: nil
        )
        #expect(results.map(\.disposition) == [.kept, .kept, .kept])
    }

    // MARK: Segments without per-word times

    @Test func anEchoIsFoundWhenNeitherSideHasWordTimes() throws {
        let results = filter.apply(
            to: [
                MeetingFixture.them(0, 10, 14, question, timed: false),
                MeetingFixture.me(0, 10.4, 14.4, question, timed: false)
            ],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .hidden)
    }

    @Test func interpolatedTimesStillKeepFarAwaySpeech() throws {
        let results = filter.apply(
            to: [
                MeetingFixture.them(0, 10, 14, question, timed: false),
                MeetingFixture.me(0, 60, 64, question, timed: false)
            ],
            themFinalizedThrough: nil
        )
        #expect(try disposition(of: "me-0", in: results) == .kept)
    }

    // MARK: The time window

    @Test func theWindowIncludesItsEdges() throws {
        let them = segment(.them, 0, words: [
            TimedWord(start: 10.0, end: 10.4, text: "alpha"),
            TimedWord(start: 10.5, end: 10.9, text: "bravo"),
            TimedWord(start: 11.0, end: 11.4, text: "charlie")
        ])
        func shifted(by offset: TimeInterval) -> TranscriptSegment {
            segment(.me, 0, words: them.words.map { TimedWord(start: $0.start + offset, end: $0.end + offset, text: $0.text) })
        }
        // Exactly 2.5 s after, and exactly 1.0 s before: both still echo.
        #expect(try disposition(of: "me-0", in: filter.apply(to: [them, shifted(by: 2.5)], themFinalizedThrough: nil)) == .hidden)
        #expect(try disposition(of: "me-0", in: filter.apply(to: [them, shifted(by: -1.0)], themFinalizedThrough: nil)) == .hidden)
        // A hair beyond either edge is not.
        #expect(try disposition(of: "me-0", in: filter.apply(to: [them, shifted(by: 2.6)], themFinalizedThrough: nil)) == .kept)
        #expect(try disposition(of: "me-0", in: filter.apply(to: [them, shifted(by: -1.1)], themFinalizedThrough: nil)) == .kept)
    }

    @Test func wordsMustAppearInTheSameOrder() throws {
        let them = MeetingFixture.them(0, 10, 12.4, "alpha bravo charlie delta echo foxtrot")
        let reversed = MeetingFixture.me(0, 10.2, 12.6, "foxtrot echo delta charlie bravo alpha")
        let results = filter.apply(to: [them, reversed], themFinalizedThrough: nil)
        // A reversed sentence shares every word but only one fits the order.
        #expect(try disposition(of: "me-0", in: results) == .kept)
    }

    // MARK: Settling

    @Test func aSegmentThatLooksRealStaysPendingUntilThemIsFarEnoughAhead() throws {
        let me = MeetingFixture.me(0, 10, 14, "I will send the contract tomorrow morning")
        // The segment ends at 14.0; it settles once Them is final through 17.0.
        #expect(filter.apply(to: [me], themFinalizedThrough: 10).first?.disposition == .pending)
        #expect(filter.apply(to: [me], themFinalizedThrough: 16.9).first?.disposition == .pending)
        #expect(filter.apply(to: [me], themFinalizedThrough: 17.0).first?.disposition == .kept)
        #expect(filter.apply(to: [me], themFinalizedThrough: 500).first?.disposition == .kept)
        #expect(filter.apply(to: [me], themFinalizedThrough: nil).first?.disposition == .kept)
    }

    @Test func aLateThemSegmentTurnsAPendingSegmentIntoAnEcho() throws {
        let me = MeetingFixture.me(0, 10.4, 14.4, question)
        let before = filter.apply(to: [me], themFinalizedThrough: 11)
        #expect(before.first?.disposition == .pending)

        // Them's segment for the same moment is finalized afterwards.
        let them = MeetingFixture.them(0, 10, 14, question)
        let after = filter.apply(to: [me, them], themFinalizedThrough: 11)
        #expect(try disposition(of: "me-0", in: after) == .hidden)
    }

    @Test func hiddenAndTrimmedDecisionsAreFinalEvenBeforeThemSettles() throws {
        let them = MeetingFixture.them(0, 10, 14, question)
        let echo = MeetingFixture.me(0, 10.4, 14.4, question)
        let mixed = segment(.me, 1, words: timedWords(question + " Yes that sounds fair to me", from: 10.4))
        let results = filter.apply(to: [them, echo, mixed], themFinalizedThrough: 12)
        #expect(try disposition(of: "me-0", in: results) == .hidden)
        #expect(try disposition(of: "me-1", in: results) == .trimmed)
    }

    // MARK: Them is never touched

    @Test func themSegmentsAreNeverAltered() throws {
        // Identical text on both sides: only Me can be the echo.
        let them = MeetingFixture.them(0, 10, 14, question)
        let me = MeetingFixture.me(0, 10.4, 14.4, question)
        let results = filter.apply(to: [me, them], themFinalizedThrough: 11)
        let themResult = try #require(results.first { $0.segment.speaker == .them })
        #expect(themResult.segment == them)
        #expect(themResult.disposition == .kept)
    }

    @Test func hiddenAndKeptSegmentsKeepTheirOriginalContent() throws {
        let them = MeetingFixture.them(0, 10, 14, question)
        let echo = MeetingFixture.me(0, 10.4, 14.4, question)
        let real = MeetingFixture.me(1, 40, 44, "Let me look at the numbers")
        let results = filter.apply(to: [them, echo, real], themFinalizedThrough: nil)
        #expect(results[1].segment == echo)
        #expect(results[2].segment == real)
        #expect(results.count == 3)
    }

    // MARK: Order and scale

    @Test func theDecisionsDoNotDependOnTheOrderSegmentsArrivedIn() throws {
        var segments: [TranscriptSegment] = []
        for index in 0..<12 {
            let start = Double(index) * 20
            segments.append(MeetingFixture.them(index, start, start + 4, question))
            // Every third Me segment is an echo, the others are real speech.
            let text = index.isMultiple(of: 3) ? question : "I will send the contract tomorrow morning"
            segments.append(MeetingFixture.me(index, start + 0.4, start + 4.4, text))
        }
        let expected = Dictionary(
            uniqueKeysWithValues: filter.apply(to: segments, themFinalizedThrough: 100).map { ($0.segment.id, $0) }
        )
        for seed in 1...5 {
            let shuffled = MeetingFixture.shuffled(segments, seed: UInt64(seed))
            for result in filter.apply(to: shuffled, themFinalizedThrough: 100) {
                #expect(expected[result.segment.id] == result)
            }
        }
        #expect(expected["me-0"]?.disposition == .hidden)
        #expect(expected["me-1"]?.disposition == .kept)
    }

    @Test func aTwoHourMeetingFiltersQuickly() {
        // Two thousand segments, about fifteen words each: more than a two-hour call produces.
        let vocabulary = (0..<400).map { "word\($0)" }
        var segments: [TranscriptSegment] = []
        for index in 0..<1_000 {
            let start = Double(index) * 7
            let themWords = (0..<15).map { vocabulary[(index * 7 + $0 * 13) % vocabulary.count] }
            segments.append(MeetingFixture.them(index, start, start + 6, themWords.joined(separator: " ")))
            // Every other Me segment echoes the previous Them segment, the rest is unrelated.
            let meWords = index.isMultiple(of: 2)
                ? themWords
                : (0..<15).map { vocabulary[(index * 11 + $0 * 17 + 5) % vocabulary.count] }
            segments.append(MeetingFixture.me(index, start + 0.4, start + 6.4, meWords.joined(separator: " ")))
        }

        let clock = ContinuousClock()
        var results: [FilteredSegment] = []
        let elapsed = clock.measure {
            results = filter.apply(to: segments, themFinalizedThrough: nil)
        }
        #expect(elapsed < .seconds(3))
        #expect(results.count == 2_000)
        #expect(results.filter { $0.disposition == .hidden }.count >= 450)
    }

    // MARK: Options

    @Test func theThresholdsCanBeTuned() throws {
        let them = MeetingFixture.them(0, 10, 12.4, "alpha bravo charlie delta echo foxtrot")
        let echoOfThree = MeetingFixture.me(0, 10.2, 12.6, "alpha bravo charlie then something else entirely")
        #expect(try disposition(of: "me-0", in: filter.apply(to: [them, echoOfThree], themFinalizedThrough: nil)) == .kept)

        var loose = EchoFilter.Options()
        loose.hideMinimumRatio = 0.4
        let looseFilter = EchoFilter(options: loose)
        #expect(try disposition(of: "me-0", in: looseFilter.apply(to: [them, echoOfThree], themFinalizedThrough: nil)) == .hidden)
    }
}
