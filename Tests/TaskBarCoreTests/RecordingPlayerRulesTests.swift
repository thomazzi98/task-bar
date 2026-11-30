import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: the player window")
struct RecordingPlayerRulesTests {
    private typealias Rules = RecordingPlayerRules

    // MARK: Keys

    @Test func spacePlaysAndPausesEscapeClosesAndTheArrowsSeek() {
        #expect(Rules.action(forKeyCode: Rules.KeyCode.space, shift: false, hasOtherModifiers: false) == .togglePlayback)
        #expect(Rules.action(forKeyCode: Rules.KeyCode.escape, shift: false, hasOtherModifiers: false) == .close)
        #expect(Rules.action(forKeyCode: Rules.KeyCode.leftArrow, shift: false, hasOtherModifiers: false) == .seek(-Rules.seekStep))
        #expect(Rules.action(forKeyCode: Rules.KeyCode.rightArrow, shift: false, hasOtherModifiers: false) == .seek(Rules.seekStep))
    }

    @Test func shiftMakesAnArrowSeekALongerWay() {
        #expect(Rules.action(forKeyCode: Rules.KeyCode.leftArrow, shift: true, hasOtherModifiers: false) == .seek(-Rules.longSeekStep))
        #expect(Rules.action(forKeyCode: Rules.KeyCode.rightArrow, shift: true, hasOtherModifiers: false) == .seek(Rules.longSeekStep))
        #expect(Rules.longSeekStep > Rules.seekStep)
    }

    @Test func aKeyWithCommandOptionOrControlIsTheSystemsAndOtherKeysAreLeftAlone() {
        for code in [Rules.KeyCode.space, Rules.KeyCode.escape, Rules.KeyCode.leftArrow, Rules.KeyCode.rightArrow] {
            #expect(Rules.action(forKeyCode: code, shift: false, hasOtherModifiers: true) == nil)
        }
        // A letter, a digit and the up and down arrows do nothing here.
        for code: UInt16 in [0, 18, 125, 126, 36] {
            #expect(Rules.action(forKeyCode: code, shift: false, hasOtherModifiers: false) == nil)
        }
    }

    // MARK: Seeking

    @Test func aSeekMovesFromWhereItIsAndNeverLeavesTheVideo() {
        #expect(Rules.seekTarget(current: 20, delta: 5, duration: 60) == 25)
        #expect(Rules.seekTarget(current: 20, delta: -5, duration: 60) == 15)
        #expect(Rules.seekTarget(current: 3, delta: -5, duration: 60) == 0)
        #expect(Rules.seekTarget(current: 58, delta: 30, duration: 60) == 60)
    }

    @Test func withoutAKnownLengthASeekOnlyStopsAtTheStart() {
        #expect(Rules.seekTarget(current: 20, delta: 500, duration: nil) == 520)
        #expect(Rules.seekTarget(current: 2, delta: -30, duration: nil) == 0)
        #expect(Rules.seekTarget(current: 2, delta: 5, duration: .nan) == 7)
    }

    @Test func nonsenseInASeekIsTreatedAsNothing() {
        #expect(Rules.seekTarget(current: .nan, delta: 5, duration: 60) == 5)
        #expect(Rules.seekTarget(current: 10, delta: .infinity, duration: 60) == 10)
    }

    @Test func theVideoOpensAtTheLinesMomentKeptWithinIt() {
        #expect(Rules.openingMoment(12.5, duration: 60) == 12.5)
        #expect(Rules.openingMoment(-3, duration: 60) == 0)
        #expect(Rules.openingMoment(60, duration: 60) < 60)
        #expect(Rules.openingMoment(500, duration: 60) < 60)
        #expect(Rules.openingMoment(7, duration: nil) == 7)
        #expect(Rules.openingMoment(.nan, duration: 60) == 0)
    }

    // MARK: Size

    private let display = CGSize(width: 1440, height: 875)

    @Test func theWindowOpensAtTheSizeThePersonLastGaveIt() {
        let size = Rules.windowSize(remembered: CGSize(width: 800, height: 500), videoSize: CGSize(width: 3024, height: 1964), available: display)
        #expect(size == CGSize(width: 800, height: 500))
    }

    @Test func aRememberedSizeIsKeptWithinTheDisplayAndAboveTheMinimum() {
        let huge = Rules.windowSize(remembered: CGSize(width: 9000, height: 7000), videoSize: nil, available: display)
        #expect(huge.width <= display.width && huge.height <= display.height)
        let tiny = Rules.windowSize(remembered: CGSize(width: 10, height: 10), videoSize: nil, available: display)
        #expect(tiny == Rules.minimumSize)
    }

    @Test func aSizeThatCannotBeUsedIsForgottenAndTheVideosOwnShapeIsUsed() {
        for bad in [CGSize.zero, CGSize(width: -1, height: 400), CGSize(width: CGFloat.nan, height: 400)] {
            let size = Rules.windowSize(remembered: bad, videoSize: CGSize(width: 1600, height: 900), available: display)
            #expect(abs(size.width / size.height - 16.0 / 9.0) < 0.05)
        }
    }

    @Test func withNothingRememberedItOpensAtAboutSixtyPercentOfTheWidthInTheVideosShape() {
        let size = Rules.windowSize(remembered: nil, videoSize: CGSize(width: 3024, height: 1964), available: display)
        #expect(abs(size.width - display.width * 0.6) < 1)
        #expect(abs(size.width / size.height - 3024.0 / 1964.0) < 0.02)
    }

    @Test func aTallVideoIsFittedToTheHeightOfTheDisplay() {
        let size = Rules.windowSize(remembered: nil, videoSize: CGSize(width: 600, height: 1800), available: display)
        #expect(size.height <= display.height * 0.7 + 1)
        #expect(size.width >= Rules.minimumSize.width)
    }

    @Test func withNoVideoSizeItIsASensibleLandscapeWindow() {
        let size = Rules.windowSize(remembered: nil, videoSize: nil, available: display)
        #expect(size.width > size.height)
        #expect(size.width >= Rules.minimumSize.width && size.height >= Rules.minimumSize.height)
    }

    @Test func aSmallDisplayStillGetsAUsableWindow() {
        let size = Rules.windowSize(remembered: nil, videoSize: nil, available: CGSize(width: 400, height: 300))
        #expect(size.width >= Rules.minimumSize.width && size.height >= Rules.minimumSize.height)
    }

    // MARK: Title

    @Test func theTitleIsTheLineOnOneLine() {
        #expect(Rules.title(forLine: "Does the same key cover refunds too?") == "Does the same key cover refunds too?")
        #expect(Rules.title(forLine: "First part\nsecond   part\n\nthird") == "First part second part third")
    }

    @Test func aLongLineIsCutForTheTitleBarWithAnEllipsis() {
        let title = Rules.title(forLine: String(repeating: "word ", count: 60))
        #expect(title.count <= 91)
        #expect(title.hasSuffix("…"))
    }

    @Test func aLineWithNoTextStillGivesTheWindowAName() {
        #expect(Rules.title(forLine: "") == "Screen recording")
        #expect(Rules.title(forLine: " \n \n ") == "Screen recording")
    }

    @Test func theWordsAreWrittenOutAndTheTitleBarButtonNamesItsPurpose() {
        #expect(Rules.defaultPlayerHelp == "Open in the default player")
        #expect(!Rules.fileMissing.isEmpty && !Rules.cannotPlay.isEmpty && !Rules.lineControlHelp.isEmpty)
    }

    // MARK: A meeting that is being recorded

    @Test func theVideoOpensPausedWhileAMeetingIsBeingRecordedOrPrepared() {
        for phase in [MeetingPhase.preparing, .recording, .paused] {
            #expect(!Rules.startsPlaying(whileMeeting: phase), "\(phase): the meeting would hear it")
        }
    }

    @Test func theVideoPlaysAsItOpensWhenNoMeetingListens() {
        for phase in [MeetingPhase.idle, .done] {
            #expect(Rules.startsPlaying(whileMeeting: phase), "\(phase)")
        }
    }

    @Test func theSentenceInTheWindowSaysItIsPausedAndWhy() {
        #expect(Rules.pausedForMeeting.hasPrefix("Paused"))
        #expect(Rules.pausedForMeeting.contains("meeting"))
        #expect(Rules.pausedForMeeting.contains("heard"))
    }
}
