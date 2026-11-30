import Foundation
import Testing
@testable import TaskBarCore

@Suite("Due date labels")
struct TaskDueLabelTests {
    /// Wednesday 2 December 2026, 10:00 in New York.
    private let now = DueFixture.instant(2026, 12, 2, 10)

    private func label(
        _ due: TaskDue, isDone: Bool = false, now: Date? = nil,
        calendar: Calendar = DueFixture.newYork, locale: Locale = DueFixture.enUS
    ) -> TaskDueLabel {
        TaskDueLabel.make(for: due, isDone: isDone, now: now ?? self.now, calendar: calendar, locale: locale)
    }

    /// The system puts a narrow no-break space before "PM"; compare with a plain one.
    private func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    // MARK: Which words

    @Test func todayTomorrowAndYesterdayAreNamed() {
        #expect(label(DueFixture.due(2026, 12, 2)).text == "Today")
        #expect(label(DueFixture.due(2026, 12, 3)).text == "Tomorrow")
        #expect(label(DueFixture.due(2026, 12, 1)).text == "Yesterday")
    }

    @Test func thenextSixDaysAreNamedByWeekday() {
        let expected = ["Fri", "Sat", "Sun", "Mon", "Tue"]
        for (offset, name) in zip(2...6, expected) {
            let text = label(DueFixture.due(2026, 12, 2).addingDays(offset)).text
            #expect(text == name, "in \(offset) days")
        }
    }

    @Test func theLastSixDaysSayHowManyDaysAgo() {
        #expect(label(DueFixture.due(2026, 11, 30)).text == "2 days ago")
        #expect(label(DueFixture.due(2026, 11, 29)).text == "3 days ago")
        #expect(label(DueFixture.due(2026, 11, 26)).text == "6 days ago")
    }

    @Test func furtherAwayItIsTheDate() {
        #expect(label(DueFixture.due(2026, 12, 9)).text == "Dec 9")
        #expect(label(DueFixture.due(2026, 11, 25)).text == "Nov 25")
    }

    @Test func aDateInAnotherYearSaysTheYear() {
        #expect(label(DueFixture.due(2027, 1, 4)).text == "Jan 4, 2027")
        #expect(label(DueFixture.due(2025, 12, 31)).text == "Dec 31, 2025")
    }

    @Test func theDateFollowsTheLocalesOrder() {
        #expect(label(DueFixture.due(2026, 12, 9), locale: DueFixture.enGB).text == "9 Dec")
    }

    // MARK: Time

    @Test func aTimeIsShownForWhatIsStillAhead() {
        #expect(label(DueFixture.due(2026, 12, 2, 15, 0), locale: DueFixture.enGB).text == "Today 15:00")
        #expect(label(DueFixture.due(2026, 12, 3, 15, 0), locale: DueFixture.enGB).text == "Tomorrow 15:00")
        // A 24-hour locale may or may not pad the hour; either way it has no AM or PM.
        let morning = label(DueFixture.due(2026, 12, 4, 9, 30), locale: DueFixture.enGB).text
        #expect(morning.hasPrefix("Fri ") && morning.hasSuffix("9:30") && !morning.contains("AM"))
        let early = label(DueFixture.due(2026, 12, 9, 8, 0), locale: DueFixture.enGB).text
        #expect(early.hasPrefix("9 Dec ") && early.hasSuffix("8:00"))
    }

    @Test func aTimeThatIsPastIsLeftOutOfAPastDay() {
        #expect(label(DueFixture.due(2026, 12, 1, 15, 0)).text == "Yesterday")
        #expect(label(DueFixture.due(2026, 11, 29, 15, 0)).text == "3 days ago")
    }

    @Test func theClockIsTwelveOrTwentyFourHoursAsTheLocaleWrites() {
        let due = DueFixture.due(2026, 12, 3, 15, 0)
        #expect(plain(label(due, locale: DueFixture.enUS).text) == "Tomorrow 3:00 PM")
        #expect(label(due, locale: DueFixture.enGB).text == "Tomorrow 15:00")
        #expect(label(due, locale: DueFixture.ptBR).text == "Tomorrow 15:00")
    }

    @Test func timesAtTheEdgesOfTheDay() {
        let midnight = TaskDueLabel.timeText(minuteOfDay: 0, locale: DueFixture.enGB)
        #expect(midnight.hasSuffix("0:00") && !midnight.contains("AM") && !midnight.contains("12"))
        #expect(TaskDueLabel.timeText(minuteOfDay: 1439, locale: DueFixture.enGB) == "23:59")
        #expect(plain(TaskDueLabel.timeText(minuteOfDay: 0, locale: DueFixture.enUS)) == "12:00 AM")
        #expect(plain(TaskDueLabel.timeText(minuteOfDay: 12 * 60, locale: DueFixture.enUS)) == "12:00 PM")
        #expect(plain(TaskDueLabel.timeText(minuteOfDay: 1439, locale: DueFixture.enUS)) == "11:59 PM")
    }

    @Test func theWeekdayFollowsTheLocale() {
        let friday = DueFixture.due(2026, 12, 4)
        #expect(label(friday, locale: DueFixture.enUS).text == "Fri")
        #expect(label(friday, locale: DueFixture.ptBR).text != "Fri")
    }

    @Test func aHandPickedDateIsWrittenInFull() {
        #expect(TaskDueLabel.fullDayText(for: DueFixture.due(2026, 12, 18), currentYear: 2026, locale: DueFixture.enUS) == "Fri, Dec 18")
        #expect(TaskDueLabel.fullDayText(for: DueFixture.due(2027, 1, 8), currentYear: 2026, locale: DueFixture.enUS) == "Fri, Jan 8, 2027")
    }

    // MARK: Late or not

    @Test func aDayIsLateOnlyOnceItIsOver() {
        #expect(label(DueFixture.due(2026, 12, 2)).tone == .normal)
        #expect(label(DueFixture.due(2026, 12, 3)).tone == .normal)
        #expect(label(DueFixture.due(2026, 12, 1)).tone == .overdue)
        #expect(label(DueFixture.due(2026, 11, 1)).tone == .overdue)
    }

    @Test func aTimeIsLateFromTheMinuteAfterIt() {
        #expect(label(DueFixture.due(2026, 12, 2, 9, 59)).tone == .overdue)
        #expect(label(DueFixture.due(2026, 12, 2, 10, 0)).tone == .normal)
        #expect(label(DueFixture.due(2026, 12, 2, 10, 1)).tone == .normal)
        // 10:00:30 is still the minute of 10:00.
        let later = DueFixture.instant(2026, 12, 2, 10, 0, 30)
        #expect(label(DueFixture.due(2026, 12, 2, 10, 0), now: later).tone == .normal)
        #expect(label(DueFixture.due(2026, 12, 2, 10, 0), now: DueFixture.instant(2026, 12, 2, 10, 1)).tone == .overdue)
    }

    @Test func aFinishedTaskIsNeverLate() {
        #expect(label(DueFixture.due(2026, 11, 1), isDone: true).tone == .normal)
        #expect(label(DueFixture.due(2026, 12, 2, 9, 0), isDone: true).tone == .normal)
        // It still says when it was due.
        #expect(label(DueFixture.due(2026, 11, 29), isDone: true).text == "3 days ago")
    }

    // MARK: Midnight, daylight saving, time zones

    @Test func tomorrowTurnsIntoTodayAtMidnightExactly() {
        let due = DueFixture.due(2026, 12, 3)
        #expect(label(due, now: DueFixture.instant(2026, 12, 2, 23, 59, 59)).text == "Tomorrow")
        #expect(label(due, now: DueFixture.instant(2026, 12, 3, 0, 0, 0)).text == "Today")
        #expect(label(due, now: DueFixture.instant(2026, 12, 3, 0, 0, 0)).tone == .normal)
        #expect(label(due, now: DueFixture.instant(2026, 12, 4, 0, 0, 0)).tone == .overdue)
    }

    @Test func aDayThatIs23HoursLongStillHasTomorrowAfterIt() {
        // Sunday 8 March 2026: New York loses an hour.
        let now = DueFixture.instant(2026, 3, 8, 12)
        #expect(label(DueFixture.due(2026, 3, 9), now: now).text == "Tomorrow")
        #expect(label(DueFixture.due(2026, 3, 8), now: now).text == "Today")
        #expect(label(DueFixture.due(2026, 3, 7), now: now).text == "Yesterday")
        // 23:30 that evening, an hour and a half before the end of a 23-hour day.
        #expect(label(DueFixture.due(2026, 3, 9), now: DueFixture.instant(2026, 3, 8, 23, 30)).text == "Tomorrow")
    }

    @Test func aDayThatIs25HoursLongStillHasTomorrowAfterIt() {
        // Sunday 1 November 2026: New York gains an hour.
        #expect(label(DueFixture.due(2026, 11, 2), now: DueFixture.instant(2026, 11, 1, 23, 30)).text == "Tomorrow")
        #expect(label(DueFixture.due(2026, 11, 1), now: DueFixture.instant(2026, 11, 1, 23, 30)).text == "Today")
        #expect(label(DueFixture.due(2026, 11, 1), now: DueFixture.instant(2026, 11, 2, 0, 30)).text == "Yesterday")
    }

    @Test func aWeekThatContainsAClockChangeIsStillSevenDays() {
        // From Wednesday 4 November 2026 (after the change) to the 8th is four days: "Sun".
        let now = DueFixture.instant(2026, 11, 4, 10)
        #expect(label(DueFixture.due(2026, 11, 8), now: now).text == "Sun")
        // And from Friday 30 October, before it, the 8th is nine days away: a date.
        #expect(label(DueFixture.due(2026, 11, 8), now: DueFixture.instant(2026, 10, 30, 10)).text == "Nov 8")
    }

    @Test func theSameMomentIsADifferentDayInAnotherTimeZone() {
        let moment = DueFixture.instant(2026, 12, 2, 23, 30)
        let due = DueFixture.due(2026, 12, 2)
        #expect(label(due, now: moment, calendar: DueFixture.newYork).text == "Today")
        #expect(label(due, now: moment, calendar: DueFixture.auckland).text == "Yesterday")
        #expect(label(due, now: moment, calendar: DueFixture.auckland).tone == .overdue)
    }

    @Test func aTimeThatTheClocksSkipIsShownAsTheOneThePersonSet() {
        let now = DueFixture.instant(2026, 3, 8, 0, 30)
        let text = label(DueFixture.due(2026, 3, 8, 2, 30), now: now, locale: DueFixture.enGB).text
        #expect(text.hasPrefix("Today ") && text.hasSuffix("2:30"), "not 03:30, which is when the clock gets there")
    }

    @Test func aMacShowingAnotherCalendarStillCountsTheSameDays() {
        var japanese = Calendar(identifier: .japanese)
        japanese.timeZone = DueFixture.newYork.timeZone
        #expect(label(DueFixture.due(2026, 12, 3), calendar: japanese).text == "Tomorrow")
        #expect(label(DueFixture.due(2026, 12, 9), calendar: japanese).text == "Dec 9")
    }
}
