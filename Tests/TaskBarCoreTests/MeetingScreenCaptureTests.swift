import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screenshot sizing")
struct ScreenshotSizingTests {
    @Test func aLargeImageIsScaledDownToTheLongEdge() {
        let size = ImageSizing.fit(width: 3840, height: 2160, maximumLongEdge: 1568)
        #expect(size.width == 1568)
        #expect(size.height == 882)
    }

    @Test func aTallImageIsLimitedByItsHeight() {
        let size = ImageSizing.fit(width: 900, height: 3000, maximumLongEdge: 1500)
        #expect(size.height == 1500)
        #expect(size.width == 450)
    }

    @Test func anImageThatAlreadyFitsIsNeverScaledUp() {
        let size = ImageSizing.fit(width: 1512, height: 982, maximumLongEdge: 1568)
        #expect(size.width == 1512)
        #expect(size.height == 982)
    }

    @Test func degenerateSizesStayAtLeastOnePixel() {
        let size = ImageSizing.fit(width: 4000, height: 1, maximumLongEdge: 100)
        #expect(size.width == 100)
        #expect(size.height == 1)
        #expect(ImageSizing.fit(width: 0, height: 0, maximumLongEdge: 100) == (1, 1))
    }
}

@Suite("Screenshot size budget")
struct JPEGBudgetTests {
    /// A made-up encoder whose output shrinks with the quality: 1 MB at full quality.
    private func encoder(_ quality: Double) -> Data? {
        Data(count: Int(1_000_000 * quality))
    }

    @Test func theBestQualityThatFitsIsUsed() throws {
        let result = try #require(JPEGBudget.smallestFitting(maximumBytes: 700_000, qualities: [0.85, 0.75, 0.65, 0.55], encode: encoder))
        #expect(result.quality == 0.65)
        #expect(result.data.count == 650_000)
    }

    @Test func aFirstTryThatFitsIsKept() throws {
        let result = try #require(JPEGBudget.smallestFitting(maximumBytes: 900_000, qualities: [0.85, 0.5], encode: encoder))
        #expect(result.quality == 0.85)
    }

    @Test func whenNothingFitsTheSmallestIsReturnedAnyway() throws {
        let result = try #require(JPEGBudget.smallestFitting(maximumBytes: 100, qualities: [0.9, 0.4, 0.7], encode: encoder))
        #expect(result.quality == 0.4)
    }

    @Test func aFailedEncodingIsSkippedAndNoEncodingAtAllIsNil() throws {
        let result = try #require(JPEGBudget.smallestFitting(maximumBytes: 700_000, qualities: [0.65, 0.5]) { quality in
            quality > 0.6 ? nil : Data(count: 10)
        })
        #expect(result.quality == 0.5)
        #expect(JPEGBudget.smallestFitting(qualities: [0.5]) { _ in nil } == nil)
    }

    @Test func theLimitsAreWhatTheAssistantTakes() {
        #expect(JPEGBudget.maximumLongEdge == 1568)
        #expect(JPEGBudget.maximumBytes < 1_000_000)
        #expect(JPEGBudget.qualities == JPEGBudget.qualities.sorted(by: >))
    }
}

@Suite("Display choice for a screenshot")
struct DisplayChoiceTests {
    private let left = DisplayRegion(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982))
    private let right = DisplayRegion(id: 2, frame: CGRect(x: 1512, y: -200, width: 2560, height: 1440))

    @Test func theDisplayHoldingTheFrontmostWindowIsChosen() throws {
        let choice = try #require(DisplayChoice.choose(
            windowFrames: [CGRect(x: 2000, y: 100, width: 800, height: 600)],
            pointer: CGPoint(x: 10, y: 10), displays: [left, right], mainDisplayID: 1
        ))
        #expect(choice.id == 2)
        #expect(choice.reason == .frontmostWindow)
    }

    @Test func aWindowAcrossTwoDisplaysBelongsToTheOneItCoversMore() throws {
        let straddling = CGRect(x: 1312, y: 100, width: 600, height: 400)
        let choice = try #require(DisplayChoice.choose(windowFrames: [straddling], pointer: nil, displays: [left, right], mainDisplayID: 1))
        // 200 points on the left display, 400 on the right.
        #expect(choice.id == 2)
    }

    @Test func theFirstWindowThatIsOnAnyDisplayDecides() throws {
        let offscreen = CGRect(x: 9000, y: 9000, width: 100, height: 100)
        let onLeft = CGRect(x: 100, y: 100, width: 300, height: 300)
        let choice = try #require(DisplayChoice.choose(windowFrames: [offscreen, onLeft], pointer: nil, displays: [left, right], mainDisplayID: 2))
        #expect(choice.id == 1)
        #expect(choice.reason == .frontmostWindow)
    }

    @Test func withoutAWindowThePointerDecides() throws {
        let choice = try #require(DisplayChoice.choose(
            windowFrames: [], pointer: CGPoint(x: 3000, y: 400), displays: [left, right], mainDisplayID: 1
        ))
        #expect(choice.id == 2)
        #expect(choice.reason == .pointer)
    }

    @Test func withNeitherTheMainDisplayIsUsed() throws {
        let choice = try #require(DisplayChoice.choose(
            windowFrames: [], pointer: CGPoint(x: -500, y: -500), displays: [left, right], mainDisplayID: 2
        ))
        #expect(choice.id == 2)
        #expect(choice.reason == .mainDisplay)
        // A main display that is not listed falls back to the first one.
        #expect(DisplayChoice.choose(windowFrames: [], pointer: nil, displays: [left, right], mainDisplayID: 99)?.id == 1)
    }

    @Test func noDisplayMeansNoChoice() {
        #expect(DisplayChoice.choose(windowFrames: [CGRect(x: 0, y: 0, width: 10, height: 10)], pointer: nil, displays: [], mainDisplayID: 1) == nil)
    }
}

@Suite("Recording from a calendar event")
struct AgendaRecordingTests {
    private func event(start: Double, end: Double, allDay: Bool = false) -> AgendaEvent {
        AgendaEvent(
            id: "e", title: "Design review",
            start: referenceDate.addingTimeInterval(start), end: referenceDate.addingTimeInterval(end), isAllDay: allDay
        )
    }

    @Test func anEventInProgressCanBeRecorded() {
        #expect(event(start: -600, end: 1_800).offersRecording(at: referenceDate))
    }

    @Test func anEventStartingWithinFiveMinutesCanBeRecorded() {
        #expect(event(start: 299, end: 3_600).offersRecording(at: referenceDate))
        #expect(event(start: 300, end: 3_600).offersRecording(at: referenceDate))
    }

    @Test func anEventFurtherAwayOrOverCannotBe() {
        #expect(!event(start: 301, end: 3_600).offersRecording(at: referenceDate))
        #expect(!event(start: -3_600, end: 0).offersRecording(at: referenceDate))
        #expect(!event(start: -3_600, end: -1).offersRecording(at: referenceDate))
    }

    @Test func anAllDayEventCannotBe() {
        #expect(!event(start: -600, end: 1_800, allDay: true).offersRecording(at: referenceDate))
    }
}

@Suite("Which event a recording belongs to")
struct EventToRecordTests {
    /// "Now" is 14:05. Offsets are seconds from it.
    private let now = referenceDate
    private let hour: TimeInterval = 3_600

    private func event(_ title: String, from start: TimeInterval, to end: TimeInterval, allDay: Bool = false) -> AgendaEvent {
        AgendaEvent(
            id: title, title: title,
            start: now.addingTimeInterval(start), end: now.addingTimeInterval(end), isAllDay: allDay
        )
    }

    @Test func aListLoadedAtNineStillFindsTheCallThatStartedAtTwo() {
        // TaskBar has run since 09:00 and the popover has not been opened since: the list is what
        // was loaded then, and the ten o'clock event in it is over. Only the list is asked, never
        // a "next event" worked out at nine.
        let morning = event("Planning", from: -4 * hour - 300, to: -3 * hour - 300)
        let call = event("Design review", from: -300, to: 25 * 60)
        let evening = event("Retro", from: 3 * hour, to: 4 * hour)
        #expect(AgendaEvent.eventToRecord(in: [morning, call, evening], at: now)?.title == "Design review")
    }

    @Test func threeMinutesBeforeACallItIsTheEvent() {
        let call = event("Design review", from: 3 * 60, to: 33 * 60)
        #expect(AgendaEvent.eventToRecord(in: [call], at: now)?.title == "Design review")
        // The Record pill offers it at the same moment: one rule for every way of starting.
        #expect(call.offersRecording(at: now))
    }

    @Test func anEventThatHasEndedIsNoOne() {
        let over = event("Planning", from: -hour, to: -1)
        #expect(AgendaEvent.eventToRecord(in: [over], at: now) == nil)
        #expect(AgendaEvent.eventToRecord(in: [], at: now) == nil)
        // Just over, and one not yet near: neither is offered.
        let far = event("Retro", from: 301, to: hour)
        #expect(AgendaEvent.eventToRecord(in: [over, far], at: now) == nil)
    }

    @Test func anAllDayEventIsNeverTheOne() {
        let banner = event("Offsite", from: -hour, to: 8 * hour, allDay: true)
        #expect(AgendaEvent.eventToRecord(in: [banner], at: now) == nil)
        let call = event("Design review", from: -60, to: hour)
        #expect(AgendaEvent.eventToRecord(in: [banner, call], at: now)?.title == "Design review")
    }

    @Test func withTwoCallsOnTheOneThatStartedLastIsChosen() {
        let long = event("Workshop", from: -2 * hour, to: hour)
        let newer = event("Quick sync", from: -600, to: 20 * 60)
        #expect(AgendaEvent.eventToRecord(in: [newer, long], at: now)?.title == "Quick sync")
        #expect(AgendaEvent.eventToRecord(in: [long, newer], at: now)?.title == "Quick sync")
    }

    @Test func theEventNamesTheDraftTheSameWayFromEveryStart() {
        // Three minutes before a call, the shortcut's draft gets the event's title and keeps the event.
        let call = event("Design review", from: 3 * 60, to: 33 * 60)
        let picked = AgendaEvent.eventToRecord(in: [call], at: now)
        let inProgress = picked.map { MeetingCalendarEvent(id: $0.id, title: $0.title, start: $0.start, end: $0.end) }
        let resolution = DraftTitle.resolve(
            title: "", event: nil, continuesAMeeting: false, inProgress: inProgress, now: now, defaultTitle: "Meeting · Wed 18 Nov 11:06"
        )
        #expect(resolution.title == "Design review")
        #expect(resolution.event?.id == "Design review")
    }
}
