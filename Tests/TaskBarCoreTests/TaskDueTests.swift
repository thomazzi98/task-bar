import Foundation
import Testing
@testable import TaskBarCore

/// Calendars and instants the due-date tests share. Everything is built from civil fields in a named
/// time zone, so no test depends on the zone of the machine that runs it.
enum DueFixture {
    static func calendar(_ identifier: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier) ?? .gmt
        return calendar
    }

    static let newYork = calendar("America/New_York")
    static let saoPaulo = calendar("America/Sao_Paulo")
    static let auckland = calendar("Pacific/Auckland")
    static let utc = calendar("UTC")

    /// The instant at that wall-clock time in `calendar`'s zone.
    static func instant(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0,
        in calendar: Calendar = newYork
    ) -> Date {
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        return calendar.date(from: parts) ?? Date.distantPast
    }

    static func due(_ year: Int, _ month: Int, _ day: Int, _ hour: Int? = nil, _ minute: Int = 0) -> TaskDue {
        TaskDue(year: year, month: month, day: day, minuteOfDay: hour.map { $0 * 60 + minute })!
    }

    static let enUS = Locale(identifier: "en_US")
    static let enGB = Locale(identifier: "en_GB")
    static let ptBR = Locale(identifier: "pt_BR")
}

@Suite("Due dates")
struct TaskDueTests {
    @Test func aDayAndATimeAreStoredAsReadableText() {
        #expect(DueFixture.due(2026, 12, 4).storedText == "2026-12-04")
        #expect(DueFixture.due(2026, 12, 4, 15, 5).storedText == "2026-12-04T15:05")
        #expect(DueFixture.due(2026, 1, 9, 0, 0).storedText == "2026-01-09T00:00")
    }

    @Test func storedTextReadsBackExactly() {
        for due in [DueFixture.due(2026, 12, 4), DueFixture.due(2028, 2, 29, 23, 59), DueFixture.due(2026, 1, 1, 0, 0)] {
            #expect(TaskDue(storedText: due.storedText) == due)
        }
    }

    @Test func aHandEditedFileMayUseASpaceOrSeconds() {
        #expect(TaskDue(storedText: "2026-12-04 15:30") == DueFixture.due(2026, 12, 4, 15, 30))
        #expect(TaskDue(storedText: "2026-12-04T15:30:45") == DueFixture.due(2026, 12, 4, 15, 30))
        #expect(TaskDue(storedText: "  2026-12-04  ") == DueFixture.due(2026, 12, 4))
    }

    @Test func textThatIsNotADateIsRefused() {
        for text in ["", "tomorrow", "12/04/2026", "2026-02-30", "2027-02-29", "2026-13-01", "2026-00-10",
                     "2026-12-04T24:00", "2026-12-04T10:60", "2026-12-04T10", "2026-12-4", "26-12-04", "2026-12-04T"] {
            #expect(TaskDue(storedText: text) == nil, "\(text)")
        }
    }

    @Test func aLeapDayExistsOnlyInLeapYears() {
        #expect(TaskDue(year: 2028, month: 2, day: 29) != nil)
        #expect(TaskDue(year: 2100, month: 2, day: 29) == nil)
        #expect(TaskDue(year: 2000, month: 2, day: 29) != nil)
    }

    @Test func aTimeOutsideTheDayIsRefused() {
        #expect(TaskDue(year: 2026, month: 12, day: 4, minuteOfDay: 1440) == nil)
        #expect(TaskDue(year: 2026, month: 12, day: 4, minuteOfDay: -1) == nil)
    }

    // MARK: Counting days

    @Test func daysAreCountedOnTheCalendar() {
        #expect(DueFixture.due(1970, 1, 1).dayNumber == 0)
        #expect(DueFixture.due(2026, 12, 5).dayNumber - DueFixture.due(2026, 12, 4).dayNumber == 1)
        // Across a month, a year and a leap day.
        #expect(DueFixture.due(2027, 1, 1).dayNumber - DueFixture.due(2026, 12, 31).dayNumber == 1)
        #expect(DueFixture.due(2028, 3, 1).dayNumber - DueFixture.due(2028, 2, 28).dayNumber == 2)
        #expect(DueFixture.due(2027, 3, 1).dayNumber - DueFixture.due(2027, 2, 28).dayNumber == 1)
        #expect(DueFixture.due(2026, 12, 4).dayNumber - DueFixture.due(2026, 1, 1).dayNumber == 337)
    }

    @Test func theWeekdayIsRight() {
        #expect(DueFixture.due(1970, 1, 1).weekday == 4)   // Thursday
        #expect(DueFixture.due(2026, 11, 30).weekday == 1) // Monday
        #expect(DueFixture.due(2026, 12, 4).weekday == 5)  // Friday
        #expect(DueFixture.due(2026, 12, 6).weekday == 0)  // Sunday
        #expect(DueFixture.due(1969, 12, 31).weekday == 3) // Wednesday, before the epoch
    }

    @Test func addingDaysCrossesMonthsYearsAndLeapDays() {
        #expect(DueFixture.due(2026, 12, 31, 9).addingDays(1) == DueFixture.due(2027, 1, 1, 9))
        #expect(DueFixture.due(2028, 2, 28).addingDays(1) == DueFixture.due(2028, 2, 29))
        #expect(DueFixture.due(2027, 2, 28).addingDays(1) == DueFixture.due(2027, 3, 1))
        #expect(DueFixture.due(2026, 3, 1).addingDays(-1) == DueFixture.due(2026, 2, 28))
        #expect(DueFixture.due(2026, 12, 4).addingDays(0) == DueFixture.due(2026, 12, 4))
        #expect(DueFixture.due(2026, 12, 4).addingDays(400).addingDays(-400) == DueFixture.due(2026, 12, 4))
    }

    @Test func aDayWithATimeIsLateFromTheMinuteAfterIt() {
        let ten = DueFixture.due(2026, 12, 2, 10, 0)
        #expect(!DueFixture.due(2026, 12, 2, 10, 0).isBefore(ten))
        #expect(DueFixture.due(2026, 12, 2, 9, 59).isBefore(ten))
        #expect(!DueFixture.due(2026, 12, 2, 10, 1).isBefore(ten))
        #expect(DueFixture.due(2026, 12, 1, 23, 59).isBefore(ten))
    }

    @Test func aDayWithNoTimeIsLateOnlyWhenItsDayIsOver() {
        let ten = DueFixture.due(2026, 12, 2, 10, 0)
        #expect(!DueFixture.due(2026, 12, 2).isBefore(ten))
        #expect(DueFixture.due(2026, 12, 1).isBefore(ten))
        #expect(!DueFixture.due(2026, 12, 3).isBefore(ten))
    }

    // MARK: The clock on the wall

    @Test func nowIsReadOnTheWallClockOfTheTimeZone() {
        // 02:30 UTC on the 1st is still the evening of the 30th in São Paulo and already the 1st's afternoon in Auckland.
        let instant = DueFixture.instant(2026, 12, 1, 2, 30, in: DueFixture.utc)
        #expect(TaskDue.current(at: instant, calendar: DueFixture.saoPaulo) == DueFixture.due(2026, 11, 30, 23, 30))
        #expect(TaskDue.current(at: instant, calendar: DueFixture.utc) == DueFixture.due(2026, 12, 1, 2, 30))
        #expect(TaskDue.current(at: instant, calendar: DueFixture.auckland) == DueFixture.due(2026, 12, 1, 15, 30))
    }

    @Test func nowUsesTheGregorianFieldsWhateverCalendarTheMacShows() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        let instant = DueFixture.instant(2026, 12, 2, 10, 0)
        #expect(TaskDue.current(at: instant, calendar: buddhist) == DueFixture.due(2026, 12, 2, 10, 0))
    }

    @Test func aDatePickersDayIsTheDayItShowsInTheZone() {
        let evening = DueFixture.instant(2026, 12, 2, 23, 30)
        #expect(TaskDue.day(of: evening, calendar: DueFixture.newYork) == DueFixture.due(2026, 12, 2))
        #expect(TaskDue.day(of: evening, calendar: DueFixture.auckland) == DueFixture.due(2026, 12, 3))
    }

    @Test func aTimeTheClocksSkipResolvesToTheNextOneThatExists() throws {
        // 02:30 on 2026-03-08 does not exist in New York: the clocks go from 02:00 to 03:00.
        let skipped = DueFixture.due(2026, 3, 8, 2, 30)
        let date = try #require(skipped.date(in: DueFixture.newYork.timeZone))
        let resolved = TaskDue.current(at: date, calendar: DueFixture.newYork)
        #expect(resolved.dayNumber == skipped.dayNumber)
        #expect((resolved.minuteOfDay ?? 0) >= 3 * 60)
    }

    @Test func aTimeTheClocksRepeatResolvesToTheFirstOne() throws {
        // 01:30 on 2026-11-01 happens twice in New York. The first, in daylight time, is 05:30 UTC.
        let date = try #require(DueFixture.due(2026, 11, 1, 1, 30).date(in: DueFixture.newYork.timeZone))
        #expect(date == DueFixture.instant(2026, 11, 1, 5, 30, in: DueFixture.utc))
    }

    // MARK: Time pickers

    @Test func aTimePickersDateKeepsEveryMinuteInEveryZone() {
        for calendar in [DueFixture.newYork, DueFixture.utc, DueFixture.auckland, DueFixture.saoPaulo] {
            for minute in stride(from: 0, to: TaskDue.minutesPerDay, by: 1) {
                let date = TaskDue.pickerDate(minuteOfDay: minute, timeZone: calendar.timeZone)
                #expect(TaskDue.minuteOfDay(ofPickerDate: date, timeZone: calendar.timeZone) == minute)
            }
        }
    }

    @Test func settingTimesAndDaysKeepsTheOtherHalf() {
        let due = DueFixture.due(2026, 12, 4, 15, 0)
        #expect(due.settingTime(nil) == DueFixture.due(2026, 12, 4))
        #expect(due.settingTime(9 * 60) == DueFixture.due(2026, 12, 4, 9, 0))
        #expect(due.settingTime(99_999) == DueFixture.due(2026, 12, 4, 23, 59))
        #expect(due.settingDay(of: DueFixture.due(2027, 1, 2)) == DueFixture.due(2027, 1, 2, 15, 0))
        #expect(DueFixture.due(2026, 12, 4).settingDay(of: DueFixture.due(2027, 1, 2, 8, 0)) == DueFixture.due(2027, 1, 2))
    }
}

@Suite("Due date shortcuts")
struct TaskDueShortcutTests {
    private func current(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 10, _ minute: Int = 0) -> TaskDue {
        DueFixture.due(year, month, day, hour, minute)
    }

    @Test func todayAndTomorrowAreDaysWithNoTime() {
        let now = current(2026, 12, 2, 14, 20)
        #expect(TaskDueShortcut.today.day(from: now) == DueFixture.due(2026, 12, 2))
        #expect(TaskDueShortcut.tomorrow.day(from: now) == DueFixture.due(2026, 12, 3))
    }

    @Test func tomorrowCrossesTheEndOfTheYear() {
        #expect(TaskDueShortcut.tomorrow.day(from: current(2026, 12, 31)) == DueFixture.due(2027, 1, 1))
    }

    @Test func nextWeekIsTheComingMondayFromEveryDayOfTheWeek() {
        // Monday 30 November to Sunday 6 December 2026: all of them mean Monday the 7th.
        for day in 30...30 + 6 {
            let from = DueFixture.due(2026, 11, 30).addingDays(day - 30)
            #expect(TaskDueShortcut.nextWeek.day(from: from) == DueFixture.due(2026, 12, 7), "from \(from.storedText)")
        }
    }

    @Test func nextWeekOnASundayIsTomorrowAndOnAMondayIsAWeekOn() {
        #expect(TaskDueShortcut.nextWeek.day(from: current(2026, 12, 6)) == DueFixture.due(2026, 12, 7))
        #expect(TaskDueShortcut.nextWeek.day(from: current(2026, 12, 7)) == DueFixture.due(2026, 12, 14))
    }

    @Test func nextWeekCrossesTheEndOfTheMonthAndOfTheYear() {
        #expect(TaskDueShortcut.nextWeek.day(from: current(2026, 12, 28)) == DueFixture.due(2027, 1, 4))
        #expect(TaskDueShortcut.nextWeek.day(from: current(2026, 12, 31)) == DueFixture.due(2027, 1, 4))
        #expect(TaskDueShortcut.nextWeek.day(from: current(2026, 6, 26)) == DueFixture.due(2026, 6, 29))
    }

    @Test func nextWeekDoesNotDependOnTheCalendarsFirstWeekday() {
        // The same Wednesday, read by a Sunday-first and a Monday-first calendar.
        var sundayFirst = DueFixture.newYork
        sundayFirst.firstWeekday = 1
        var mondayFirst = DueFixture.newYork
        mondayFirst.firstWeekday = 2
        let now = DueFixture.instant(2026, 12, 2, 10)
        #expect(TaskDueShortcut.nextWeek.applying(to: nil, now: now, calendar: sundayFirst)
            == TaskDueShortcut.nextWeek.applying(to: nil, now: now, calendar: mondayFirst))
    }

    @Test func aQuickChoiceKeepsTheTimeTheTaskAlreadyHas() {
        let now = DueFixture.instant(2026, 12, 2, 10)
        let existing = DueFixture.due(2026, 12, 20, 15, 30)
        #expect(TaskDueShortcut.tomorrow.applying(to: existing, now: now, calendar: DueFixture.newYork)
            == DueFixture.due(2026, 12, 3, 15, 30))
        #expect(TaskDueShortcut.tomorrow.applying(to: nil, now: now, calendar: DueFixture.newYork) == DueFixture.due(2026, 12, 3))
    }

    @Test func aQuickChoiceReadsTodayInTheZoneOfTheCalendar() {
        // 23:30 in New York is already the next day in Auckland.
        let now = DueFixture.instant(2026, 12, 2, 23, 30)
        #expect(TaskDueShortcut.today.applying(to: nil, now: now, calendar: DueFixture.newYork) == DueFixture.due(2026, 12, 2))
        #expect(TaskDueShortcut.today.applying(to: nil, now: now, calendar: DueFixture.auckland) == DueFixture.due(2026, 12, 3))
    }

    @Test func theChoiceInUseIsTheOneWhoseDayItIs() {
        let now = DueFixture.instant(2026, 12, 2, 10)
        let tomorrow = DueFixture.due(2026, 12, 3, 8, 0)
        #expect(TaskDueShortcut.tomorrow.matches(tomorrow, now: now, calendar: DueFixture.newYork))
        #expect(!TaskDueShortcut.today.matches(tomorrow, now: now, calendar: DueFixture.newYork))
        #expect(!TaskDueShortcut.nextWeek.matches(tomorrow, now: now, calendar: DueFixture.newYork))
    }

    @Test func theSuggestedTimeIsNeverOneThatIsAlreadyOver() {
        let calendar = DueFixture.newYork
        func suggested(on day: TaskDue, at hour: Int, _ minute: Int = 0) -> Int {
            TaskDue.suggestedMinute(on: day, now: DueFixture.instant(2026, 12, 2, hour, minute), calendar: calendar)
        }
        let today = DueFixture.due(2026, 12, 2)
        #expect(suggested(on: DueFixture.due(2026, 12, 3), at: 16) == 9 * 60)
        #expect(suggested(on: today, at: 8, 59) == 9 * 60)
        #expect(suggested(on: today, at: 9, 0) == 10 * 60)
        #expect(suggested(on: today, at: 14, 20) == 15 * 60)
        #expect(suggested(on: today, at: 23, 30) == 23 * 60 + 59)
        #expect(suggested(on: DueFixture.due(2026, 12, 1), at: 16) == 9 * 60)
    }
}

@Suite("Due dates in the tasks file")
struct TaskDueStorageTests {
    @Test func aDueDateSurvivesSavingAndLoading() throws {
        let task = TaskItem(title: "Send the quote", due: DueFixture.due(2026, 12, 4, 15, 30))
        let data = try JSONFileStore<TaskDocument>.makeEncoder().encode(TaskDocument(tasks: [task]))
        let loaded = try JSONFileStore<TaskDocument>.makeDecoder().decode(TaskDocument.self, from: data)
        #expect(loaded.tasks.first?.due == DueFixture.due(2026, 12, 4, 15, 30))
        #expect(String(decoding: data, as: UTF8.self).contains(#""due" : "2026-12-04T15:30""#))
    }

    @Test func aTaskWithoutADateWritesNoKeyForIt() throws {
        let data = try JSONFileStore<TaskDocument>.makeEncoder().encode(TaskDocument(tasks: [TaskItem(title: "Plain")]))
        #expect(!String(decoding: data, as: UTF8.self).contains("due"))
    }

    @Test func aFileWrittenBeforeDueDatesExistedLoadsUnchanged() throws {
        let json = """
        {"schemaVersion":1,"tasks":[{"id":"6F2C0F0E-5B7A-4C1D-9E3A-2D8B7A1C4E90","title":"Old","isDone":false,
        "priority":"high","createdAt":"2026-01-02T03:04:05Z","updatedAt":"2026-01-02T03:04:05Z","notes":"","children":[]}]}
        """
        let document = try JSONFileStore<TaskDocument>.makeDecoder().decode(TaskDocument.self, from: Data(json.utf8))
        #expect(document.tasks.first?.due == nil)
        #expect(document.tasks.first?.priority == .high)
        #expect(document.schemaVersion == TaskDocument.currentSchemaVersion)
    }

    @Test func theSchemaVersionDoesNotChangeSoThePreviousVersionKeepsReadingTheFile() {
        #expect(TaskDocument.currentSchemaVersion == 1)
    }

    @Test func aDateThatIsNotOneLosesTheDateAndNothingElse() throws {
        for value in [#""soon""#, #""2026-02-30""#, "42", "true", "null", "{}"] {
            let json = #"{"title":"Keep me","notes":"n","due":\#(value),"children":[{"title":"Child"}]}"#
            let task = try JSONFileStore<TaskItem>.makeDecoder().decode(TaskItem.self, from: Data(json.utf8))
            #expect(task.due == nil, "\(value)")
            #expect(task.title == "Keep me" && task.notes == "n" && task.children.map(\.title) == ["Child"])
        }
    }

    @Test func aSubtaskCanHaveItsOwnDate() throws {
        let child = TaskItem(title: "Step", due: DueFixture.due(2026, 12, 5))
        let parent = TaskItem(title: "Goal", children: [child])
        let data = try JSONFileStore<TaskDocument>.makeEncoder().encode(TaskDocument(tasks: [parent]))
        let loaded = try JSONFileStore<TaskDocument>.makeDecoder().decode(TaskDocument.self, from: data)
        #expect(loaded.tasks.first?.due == nil)
        #expect(loaded.tasks.first?.children.first?.due == DueFixture.due(2026, 12, 5))
    }
}

@Suite("Task URL command")
struct TaskURLCommandTests {
    private let id = UUID()

    private func command(_ text: String) -> URLCommand? {
        URL(string: text).flatMap(URLCommand.init(url:))
    }

    @Test func aTaskLinkShowsThatTask() {
        #expect(command("taskbar://task/\(id.uuidString)") == .showTask(id))
        #expect(command("taskbar://task/\(id.uuidString.lowercased())") == .showTask(id))
    }

    @Test func aTaskLinkWithoutAnIdentifierIsNotACommand() {
        #expect(command("taskbar://task") == nil)
        #expect(command("taskbar://task/") == nil)
        #expect(command("taskbar://task/not-an-id") == nil)
    }

    @Test func theLogNameCarriesNothingOfTheTask() {
        #expect(URLCommand.showTask(id).name == "task")
    }

    @Test func showingATaskIsNeverHeldBackByAMeeting() {
        #expect(!URLCommand.showTask(id).isIgnored(whileMeeting: .recording))
    }
}

@Suite("Due dates from a meeting")
struct MeetingDueDateTests {
    private let meeting = Meeting(title: "Planning", startedAt: referenceDate)

    private func task(for item: MeetingActionItem) -> TaskItem {
        MeetingExport.task(for: meeting, items: [item], now: referenceDate).children[0]
    }

    @Test func aDateTheSummaryResolvedBecomesTheDueDate() {
        let child = task(for: MeetingActionItem(owner: "Me", title: "Send the quote", due: "2026-12-04", isMine: true))
        #expect(child.due == DueFixture.due(2026, 12, 4))
        #expect(child.title == "Send the quote", "the date is shown by the list, not repeated in the title")
        #expect(child.notes.contains("Due: 2026-12-04"), "and the notes still say what the summary wrote")
    }

    @Test func aDateWithATimeKeepsTheTime() {
        #expect(task(for: MeetingActionItem(title: "Call", due: "2026-12-04 15:30")).due == DueFixture.due(2026, 12, 4, 15, 30))
    }

    @Test func aDateWrittenAnyOtherWayIsNotGuessedAt() {
        for written in ["next week", "Friday", "sexta", "04/12/2026", "2026-12-04 (Friday)", "2026-02-30", "soon"] {
            let child = task(for: MeetingActionItem(title: "Book the room", due: written))
            #expect(child.due == nil, "\(written)")
            #expect(child.title == "Book the room (due \(written))", "it stays in the title as written")
        }
    }

    @Test func anItemWithNoDateHasNone() {
        let child = task(for: MeetingActionItem(title: "Book the room"))
        #expect(child.due == nil && child.title == "Book the room")
    }

    @Test func theSummaryParserAndTheExportAgreeOnTheFormatThePromptAsksFor() {
        let markdown = "## Action items\n\n- [ ] **Me**: Send the quote (due: 2026-12-04) [12:34]\n- [ ] **Ana**: Confirm (due: next week)\n"
        let items = MeetingSummaryParser.actionItems(in: markdown)
        let children = MeetingExport.task(for: meeting, items: items, now: referenceDate).children
        #expect(children.map(\.due) == [DueFixture.due(2026, 12, 4), nil])
    }
}
