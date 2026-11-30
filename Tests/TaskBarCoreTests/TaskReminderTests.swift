import Foundation
import Testing
@testable import TaskBarCore

@Suite("Task reminders")
struct TaskReminderTests {
    /// Wednesday 2 December 2026, 10:00 in New York.
    private let now = DueFixture.instant(2026, 12, 2, 10)
    private let calendar = DueFixture.newYork
    private let settings = TaskReminderSettings(isEnabled: true, allDayMinute: 9 * 60)

    private func wanted(
        _ tasks: [TaskItem], settings: TaskReminderSettings? = nil, now: Date? = nil,
        isQuiet: Bool = false, limit: Int = TaskReminders.maximumScheduled
    ) -> [TaskReminder] {
        TaskReminders.wanted(
            in: tasks, settings: settings ?? self.settings, now: now ?? self.now,
            calendar: calendar, isQuiet: isQuiet, limit: limit
        )
    }

    // MARK: Which tasks remind

    @Test func aTaskWithATimeRemindsAtThatTime() throws {
        let task = TaskItem(title: "Call the bank", due: DueFixture.due(2026, 12, 3, 15, 30))
        let reminder = try #require(wanted([task]).first)
        #expect(reminder.fire == DueFixture.due(2026, 12, 3, 15, 30))
        #expect(!reminder.isAllDay)
        #expect(reminder.taskID == task.id)
        #expect(reminder.identifier == TaskReminders.identifier(for: task.id))
        #expect(reminder.body(locale: DueFixture.enGB) == "Due at 15:30")
    }

    @Test func aTimedReminderNamesTheTimeSoALateDeliveryIsStillTrue() throws {
        let task = TaskItem(title: "Call the bank", due: DueFixture.due(2026, 12, 3, 15, 0))
        let reminder = try #require(wanted([task]).first)
        #expect(!reminder.body(locale: DueFixture.enGB).lowercased().contains("now"))
        // The time follows the locale's clock, as the rows of the list do.
        #expect(reminder.body(locale: DueFixture.enGB) == "Due at 15:00")
        let american = reminder.body(locale: DueFixture.enUS)
        #expect(american.hasPrefix("Due at 3:00") && american.hasSuffix("PM"))
        #expect(reminder.body(locale: DueFixture.ptBR) == "Due at 15:00")
    }

    @Test func aDayOnlyReminderSaysTodayWhateverTheLocale() throws {
        let task = TaskItem(title: "Renew the domain", due: DueFixture.due(2026, 12, 4))
        let reminder = try #require(wanted([task]).first)
        for locale in [DueFixture.enGB, DueFixture.enUS, DueFixture.ptBR] {
            #expect(reminder.body(locale: locale) == "Due today")
        }
    }

    @Test func aTaskWithOnlyADayRemindsAtTheTimeOfDayFromSettings() throws {
        let task = TaskItem(title: "Renew the domain", due: DueFixture.due(2026, 12, 4))
        let reminder = try #require(wanted([task]).first)
        #expect(reminder.fire == DueFixture.due(2026, 12, 4, 9, 0))
        #expect(reminder.isAllDay)
        #expect(reminder.body(locale: DueFixture.enGB) == "Due today")

        let later = TaskReminderSettings(isEnabled: true, allDayMinute: 17 * 60 + 30)
        #expect(try #require(wanted([task], settings: later).first).fire == DueFixture.due(2026, 12, 4, 17, 30))
    }

    @Test func nothingRemindsWhenRemindersAreOff() {
        let task = TaskItem(title: "A", due: DueFixture.due(2026, 12, 4, 9))
        #expect(wanted([task], settings: TaskReminderSettings(isEnabled: false)).isEmpty)
    }

    @Test func aFinishedTaskDoesNotRemind() {
        let task = TaskItem(title: "A", isDone: true, due: DueFixture.due(2026, 12, 4, 9))
        #expect(wanted([task]).isEmpty)
    }

    @Test func aTaskWithoutADateDoesNotRemind() {
        #expect(wanted([TaskItem(title: "A")]).isEmpty)
    }

    @Test func aMomentThatHasPassedIsNotDeliveredLate() {
        let tasks = [
            TaskItem(title: "yesterday", due: DueFixture.due(2026, 12, 1, 15, 0)),
            TaskItem(title: "earlier today", due: DueFixture.due(2026, 12, 2, 9, 0)),
            TaskItem(title: "today, day only", due: DueFixture.due(2026, 12, 2))
        ]
        // 09:00 has passed at 10:00, so a task due today with no time has no reminder either.
        #expect(wanted(tasks).isEmpty)
    }

    @Test func aDayOnlyTaskDueTodayStillRemindsWhenTheTimeOfDayIsAhead() throws {
        let task = TaskItem(title: "today", due: DueFixture.due(2026, 12, 2))
        let early = DueFixture.instant(2026, 12, 2, 8, 30)
        #expect(try #require(wanted([task], now: early).first).fire == DueFixture.due(2026, 12, 2, 9, 0))
    }

    @Test func theMinuteItselfIsPastAndTheNextOneIsAhead() {
        let task = TaskItem(title: "A", due: DueFixture.due(2026, 12, 2, 10, 0))
        #expect(wanted([task], now: DueFixture.instant(2026, 12, 2, 10, 0, 0)).isEmpty)
        #expect(wanted([task], now: DueFixture.instant(2026, 12, 2, 9, 59, 59)).count == 1)
        let next = TaskItem(title: "B", due: DueFixture.due(2026, 12, 2, 10, 1))
        #expect(wanted([next], now: DueFixture.instant(2026, 12, 2, 10, 0, 59)).count == 1)
    }

    @Test func subtasksRemindOnTheirOwnAtAnyDepth() {
        let deep = TaskItem(title: "deep", due: DueFixture.due(2026, 12, 5, 8))
        let child = TaskItem(title: "child", children: [deep])
        let parent = TaskItem(title: "parent", due: DueFixture.due(2026, 12, 4, 8), children: [child])
        #expect(wanted([parent]).map(\.title) == ["parent", "deep"])
    }

    @Test func aFinishedParentDoesNotSilenceItsOpenSubtask() {
        let child = TaskItem(title: "child", due: DueFixture.due(2026, 12, 4, 8))
        let parent = TaskItem(title: "parent", isDone: true, due: DueFixture.due(2026, 12, 3, 8), children: [child])
        #expect(wanted([parent]).map(\.title) == ["child"])
    }

    @Test func theNearestComeFirstAndTheOnesThatDoNotFitAreLeftForNextTime() {
        let tasks = (1...5).map { index in
            TaskItem(title: "t\(index)", due: DueFixture.due(2026, 12, 2).addingDays(6 - index).settingTime(11 * 60))
        }
        #expect(wanted(tasks).map(\.title) == ["t5", "t4", "t3", "t2", "t1"])
        #expect(wanted(tasks, limit: 2).map(\.title) == ["t5", "t4"])
        #expect(wanted(tasks, limit: 0).isEmpty)
    }

    /// Sixty tasks, an hour apart in the daytime, nearest first.
    private func sixtyTasks() -> [TaskItem] {
        (0..<60).map { index in
            TaskItem(title: "t\(index)", due: DueFixture.due(2026, 12, 3 + index / 16, 6 + index % 16))
        }
    }

    @Test func tasksTakeFortyEightOfTheSixtyFourSlotsAndLeaveTheRestToTheAgenda() {
        #expect(TaskReminders.maximumScheduled == 48)
        let found = wanted(sixtyTasks())
        #expect(found.count == 48)
        #expect(found.map(\.title) == (0..<48).map { "t\($0)" })
    }

    @Test func whenTheNearestOneHasFiredTheNextOneThatDidNotFitIsWanted() {
        let tasks = sixtyTasks()
        #expect(!wanted(tasks).map(\.title).contains("t48"))
        // t0 is due at 06:00 on the 3rd: half an hour later it is past, and the 49th takes its place.
        let later = wanted(tasks, now: DueFixture.instant(2026, 12, 3, 6, 30)).map(\.title)
        #expect(later.count == 48)
        #expect(!later.contains("t0") && later.contains("t48"))
        #expect(!later.contains("t49"))
    }

    @Test func twoTasksAtTheSameMomentComeInAStableOrder() {
        let tasks = (0..<6).map { TaskItem(title: "t\($0)", due: DueFixture.due(2026, 12, 4, 8)) }
        #expect(wanted(tasks).map(\.identifier) == wanted(tasks.reversed()).map(\.identifier))
    }

    @Test func aMeetingMakesEveryReminderQuiet() {
        let task = TaskItem(title: "A", due: DueFixture.due(2026, 12, 4, 9))
        #expect(wanted([task], isQuiet: true).allSatisfy { $0.isQuiet })
        #expect(wanted([task], isQuiet: false).allSatisfy { !$0.isQuiet })
    }

    @Test func todayIsReadInTheTimeZoneOfTheCalendar() {
        // 23:30 in New York on the 2nd is the 3rd in Auckland, where a task due on the 3rd at 09:00 is already past.
        let task = TaskItem(title: "A", due: DueFixture.due(2026, 12, 3, 9, 0))
        let moment = DueFixture.instant(2026, 12, 2, 23, 30)
        #expect(wanted([task], now: moment).count == 1)
        let auckland = TaskReminders.wanted(in: [task], settings: settings, now: moment, calendar: DueFixture.auckland)
        #expect(auckland.isEmpty)
    }

    // MARK: What the notification says

    @Test func theNotificationCarriesTheTitleWithoutItsTagsAndNothingElse() throws {
        var task = TaskItem(title: "Send the quote #work #q4", due: DueFixture.due(2026, 12, 4, 9))
        task.notes = "Secret: the client is X"
        let reminder = try #require(wanted([task]).first)
        #expect(reminder.title == "Send the quote")
        #expect(!reminder.body(locale: DueFixture.enGB).contains("Secret") && !reminder.title.contains("Secret"))
    }

    @Test func aLongTitleIsCutAndABlankOneIsNamed() throws {
        let long = TaskItem(title: String(repeating: "word ", count: 80), due: DueFixture.due(2026, 12, 4, 9))
        let cut = try #require(wanted([long]).first).title
        #expect(cut.count <= 140 && cut.hasSuffix("\u{2026}"))
        let blank = TaskItem(title: "   ", due: DueFixture.due(2026, 12, 4, 9))
        #expect(try #require(wanted([blank]).first).title == "A task")
        let onlyTags = TaskItem(title: "#work", due: DueFixture.due(2026, 12, 4, 9))
        #expect(try #require(wanted([onlyTags]).first).title == "#work")
    }

    // MARK: Identifiers

    @Test func theIdentifierIsDerivedFromTheTaskAndReadsBack() {
        let id = UUID()
        let identifier = TaskReminders.identifier(for: id)
        #expect(identifier.hasPrefix(TaskReminders.identifierPrefix))
        #expect(TaskReminders.taskID(fromIdentifier: identifier) == id)
        #expect(TaskReminders.taskID(fromIdentifier: "taskbar.event.\(id.uuidString)") == nil)
        #expect(TaskReminders.taskID(fromIdentifier: TaskReminders.identifierPrefix + "nope") == nil)
        #expect(TaskReminders.taskID(fromIdentifier: id.uuidString) == nil)
    }

    @Test func theIdentifiersDoNotCollideWithTheCalendarsOrTheAgents() {
        #expect(!"taskbar.event.".hasPrefix(TaskReminders.identifierPrefix))
        #expect(!"taskbar.agent.".hasPrefix(TaskReminders.identifierPrefix))
        #expect(!TaskReminders.identifierPrefix.hasPrefix("taskbar.event."))
    }
}

@Suite("Reconciling the schedule")
struct TaskReminderPlanTests {
    private let calendar = DueFixture.newYork

    private func reminder(_ title: String = "A", day: Int = 4, hour: Int = 9, quiet: Bool = false, id: UUID = UUID()) -> TaskReminder {
        TaskReminder(taskID: id, title: title, fire: DueFixture.due(2026, 12, day, hour, 0), isAllDay: false, isQuiet: quiet)
    }

    private func pending(_ reminder: TaskReminder) -> PendingTaskReminder {
        PendingTaskReminder(identifier: reminder.identifier, reminder: reminder)
    }

    @Test func withNothingScheduledEverythingWantedIsAdded() {
        let wanted = [reminder("a"), reminder("b")]
        let plan = TaskReminders.plan(wanted: wanted, pending: [])
        #expect(plan.add == wanted)
        #expect(plan.removeIdentifiers.isEmpty)
    }

    @Test func aScheduleThatAlreadyMatchesNeedsNothing() {
        let wanted = [reminder("a"), reminder("b")]
        #expect(TaskReminders.plan(wanted: wanted, pending: wanted.map(pending)).isEmpty)
        #expect(TaskReminders.plan(wanted: [], pending: []).isEmpty)
    }

    @Test func aChangedTitleDateOrDeliveryIsScheduledAgainInPlace() {
        let id = UUID()
        let old = reminder("old", id: id)
        for changed in [reminder("new", id: id), reminder("old", day: 5, id: id), reminder("old", hour: 10, id: id), reminder("old", quiet: true, id: id)] {
            let plan = TaskReminders.plan(wanted: [changed], pending: [pending(old)])
            #expect(plan.add == [changed])
            #expect(plan.removeIdentifiers.isEmpty, "replacing keeps the identifier")
        }
    }

    @Test func aReminderWhoseTaskIsGoneDoneOrWithoutADateIsRemoved() {
        let kept = reminder("kept")
        let gone = reminder("gone")
        let plan = TaskReminders.plan(wanted: [kept], pending: [pending(kept), pending(gone)])
        #expect(plan.add.isEmpty)
        #expect(plan.removeIdentifiers == [gone.identifier])
    }

    @Test func aRequestThatCannotBeReadIsReplacedWhenWantedAndRemovedWhenNot() {
        let wanted = reminder("wanted")
        let stray = PendingTaskReminder(identifier: TaskReminders.identifier(for: UUID()), reminder: nil)
        let unreadable = PendingTaskReminder(identifier: wanted.identifier, reminder: nil)
        let plan = TaskReminders.plan(wanted: [wanted], pending: [unreadable, stray])
        #expect(plan.add == [wanted])
        #expect(plan.removeIdentifiers == [stray.identifier])
    }

    @Test func aRepeatedPendingIdentifierIsRemovedOnce() {
        let gone = reminder("gone")
        let plan = TaskReminders.plan(wanted: [], pending: [pending(gone), pending(gone)])
        #expect(plan.removeIdentifiers == [gone.identifier])
    }

    @Test func theWholeCycleLeavesTheScheduleMatchingTheTasks() {
        let now = DueFixture.instant(2026, 12, 2, 10)
        var held: [TaskReminder] = []
        var first = TaskItem(title: "first", due: DueFixture.due(2026, 12, 4, 9))
        let second = TaskItem(title: "second", due: DueFixture.due(2026, 12, 5))

        func plan(for tasks: [TaskItem]) -> TaskReminderPlan {
            TaskReminders.plan(
                wanted: TaskReminders.wanted(in: tasks, settings: TaskReminderSettings(), now: now, calendar: calendar),
                pending: held.map(pending)
            )
        }
        func carryOut(_ plan: TaskReminderPlan) {
            held.removeAll { plan.removeIdentifiers.contains($0.identifier) || plan.add.map(\.identifier).contains($0.identifier) }
            held.append(contentsOf: plan.add)
        }

        carryOut(plan(for: [first, second]))
        #expect(held.count == 2)
        #expect(plan(for: [first, second]).isEmpty)

        // The date is cleared: its reminder goes, the other stays.
        first.due = nil
        carryOut(plan(for: [first, second]))
        #expect(held.map(\.taskID) == [second.id])

        // A date again, but the task is done: nothing new is scheduled.
        first.due = DueFixture.due(2026, 12, 6, 9)
        first.isDone = true
        #expect(plan(for: [first, second]).add.isEmpty)

        // The second task is deleted.
        carryOut(plan(for: [first]))
        #expect(held.isEmpty)
    }
}

@Suite("Trigger fields")
struct TaskReminderTriggerTests {
    private let reminder = TaskReminder(
        taskID: UUID(), title: "A", fire: DueFixture.due(2026, 12, 4, 15, 30), isAllDay: false, isQuiet: false
    )

    @Test func aGregorianMacGetsPlainFieldsWithNoTimeZoneAndNoEra() {
        let fields = reminder.triggerComponents(in: DueFixture.newYork)
        #expect(fields.year == 2026 && fields.month == 12 && fields.day == 4)
        #expect(fields.hour == 15 && fields.minute == 30)
        #expect(fields.era == nil)
        #expect(fields.timeZone == nil, "so it is 15:30 wherever the Mac is")
        #expect(fields.calendar == nil || fields.calendar?.identifier == .gregorian)
    }

    @Test func theFieldsReadBackToTheSameMomentInEveryCalendar() {
        let identifiers: [Calendar.Identifier] = [.gregorian, .buddhist, .japanese, .republicOfChina, .hebrew, .islamicCivil, .persian]
        for identifier in identifiers {
            var calendar = Calendar(identifier: identifier)
            calendar.timeZone = DueFixture.newYork.timeZone
            let fields = reminder.triggerComponents(in: calendar)
            #expect(TaskReminder.fire(from: fields, calendar: calendar) == reminder.fire, "\(identifier)")
        }
    }

    @Test func aBuddhistCalendarCountsItsYearsFromItsOwnEra() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = DueFixture.newYork.timeZone
        let fields = reminder.triggerComponents(in: buddhist)
        #expect(fields.year == 2569)
        #expect(fields.era != nil)
    }
}

@Suite("Reminder notes and settings")
struct TaskReminderNoteTests {
    private let now = DueFixture.instant(2026, 12, 2, 10)
    private let settings = TaskReminderSettings(isEnabled: true, allDayMinute: 9 * 60)

    private func note(
        _ due: TaskDue, isDone: Bool = false, _ availability: TaskReminderAvailability = .allowed
    ) -> TaskReminderNote? {
        TaskReminderNote.make(
            for: due, isDone: isDone, availability: availability, settings: settings,
            now: now, calendar: DueFixture.newYork, locale: DueFixture.enGB
        )
    }

    @Test func aReminderToComeSaysWhen() {
        let morning = note(DueFixture.due(2026, 12, 3))?.text ?? ""
        #expect(morning.hasPrefix("Reminder: Tomorrow ") && morning.hasSuffix("9:00"))
        #expect(note(DueFixture.due(2026, 12, 3, 15, 30))?.text == "Reminder: Tomorrow 15:30")
        #expect(note(DueFixture.due(2026, 12, 3))?.isProblem == false)
    }

    @Test func aMomentThatHasPassedSaysThereIsNoReminder() {
        #expect(note(DueFixture.due(2026, 12, 2))?.text == "No reminder: that time has passed.")
        #expect(note(DueFixture.due(2026, 12, 2, 9, 0))?.text == "No reminder: that time has passed.")
        #expect(note(DueFixture.due(2026, 12, 2, 10, 0))?.text == "No reminder: that time has passed.")
        #expect(note(DueFixture.due(2026, 12, 2, 10, 1))?.text == "Reminder: Today 10:01")
    }

    @Test func refusedNotificationsAreSaidPlainlyWithAWayToFixIt() throws {
        let denied = try #require(note(DueFixture.due(2026, 12, 3), .denied))
        #expect(denied.isProblem && denied.offersSystemSettings)
        #expect(denied.text.contains("System Settings"))
        // The due date itself is not the subject: the note is about the reminder.
        #expect(!denied.text.lowercased().contains("due date"))
    }

    @Test func remindersTurnedOffInSettingsAreNotAProblemWithTheMac() throws {
        let off = try #require(note(DueFixture.due(2026, 12, 3), .off))
        #expect(!off.isProblem && !off.offersSystemSettings)
    }

    @Test func aFinishedTaskSaysNothingAboutReminders() {
        #expect(note(DueFixture.due(2026, 12, 3), isDone: true) == nil)
    }

    @Test func beforeNotificationsAreAskedForTheRowDoesNotPromiseAReminder() throws {
        // A date that arrived with the task (a meeting's action items) schedules nothing until the
        // person picks one here, which is what asks. The row must not say "Reminder: Tomorrow".
        let notAsked = try #require(note(DueFixture.due(2026, 12, 3, 15), .notAsked))
        #expect(notAsked != note(DueFixture.due(2026, 12, 3, 15), .allowed))
        #expect(!notAsked.text.hasPrefix("Reminder:"))
        #expect(notAsked.text.hasPrefix("No reminder yet"))
        #expect(notAsked.isProblem && !notAsked.offersSystemSettings, "something to do, but not in System Settings")
    }

    @Test func aMomentThatHasPassedIsNotWorthAskingFor() {
        #expect(note(DueFixture.due(2026, 12, 2, 9), .notAsked)?.text == "No reminder: that time has passed.")
    }

    @Test func theAllDayTimesOfferedIncludeTheOneStored() {
        let choices = TaskReminderSettings.allDayChoices(including: 9 * 60)
        #expect(choices.first == 6 * 60 && choices.last == 22 * 60 && choices.count == 17)
        #expect(choices.contains(9 * 60))
        let odd = TaskReminderSettings.allDayChoices(including: 9 * 60 + 30)
        #expect(odd.contains(9 * 60 + 30) && odd == odd.sorted() && odd.count == 18)
        #expect(TaskReminderSettings.allDayChoices(including: 3 * 60).first == 3 * 60)
    }

    @Test func theAllDayTimeIsKeptInsideTheDay() {
        #expect(TaskReminderSettings(allDayMinute: -5).allDayMinute == 0)
        #expect(TaskReminderSettings(allDayMinute: 99_999).allDayMinute == 1439)
        #expect(TaskReminderSettings().allDayMinute == 9 * 60)
        #expect(TaskReminderSettings().isEnabled)
    }
}

@Suite("Reminders already delivered")
struct DeliveredTaskReminderTests {
    private let now = DueFixture.instant(2026, 12, 2, 10)
    private let calendar = DueFixture.newYork

    private func stale(_ delivered: [String], in tasks: [TaskItem]) -> [String] {
        let wanted = TaskReminders.wanted(in: tasks, settings: TaskReminderSettings(), now: now, calendar: calendar)
        return TaskReminders.staleDelivered(
            identifiers: delivered, openDue: TaskReminders.openDueTaskIDs(in: tasks), wanted: wanted
        )
    }

    private func delivered(_ task: TaskItem) -> String { TaskReminders.identifier(for: task.id) }

    @Test func aReminderOfATaskThatIsStillOpenAndDueStaysEvenWhenItsMomentHasPassed() {
        // It just arrived: 09:00 has passed at 10:00 and the task is still due and open.
        let task = TaskItem(title: "A", due: DueFixture.due(2026, 12, 2, 9))
        #expect(stale([delivered(task)], in: [task]).isEmpty)
    }

    @Test func aReminderOfATaskThatIsDoneDeletedOrWithoutADateIsTakenAway() {
        let done = TaskItem(title: "done", isDone: true, due: DueFixture.due(2026, 12, 2, 9))
        let undated = TaskItem(title: "undated")
        let deleted = TaskItem(title: "deleted", due: DueFixture.due(2026, 12, 2, 9))
        let open = TaskItem(title: "open", due: DueFixture.due(2026, 12, 2, 9))
        let ids = [done, undated, deleted, open].map(delivered)
        // `deleted` is not in the list any more.
        #expect(Set(stale(ids, in: [done, undated, open])) == [delivered(done), delivered(undated), delivered(deleted)])
    }

    @Test func aReminderOfATaskMovedToALaterMomentIsTakenAwayBecauseANewOneIsComing() {
        let moved = TaskItem(title: "moved", due: DueFixture.due(2026, 12, 4, 9))
        #expect(stale([delivered(moved)], in: [moved]) == [delivered(moved)])
    }

    @Test func aDoneParentOrAnOpenSubtaskAreJudgedOnTheirOwn() {
        let child = TaskItem(title: "child", due: DueFixture.due(2026, 12, 2, 9))
        let parent = TaskItem(title: "parent", isDone: true, due: DueFixture.due(2026, 12, 2, 9), children: [child])
        #expect(Set(stale([delivered(parent), delivered(child)], in: [parent])) == [delivered(parent)])
    }

    @Test func onlyTaskRemindersAreEverNamed() {
        let strays = ["taskbar.event.abc", "taskbar.agent.\(UUID().uuidString)", TaskReminders.identifierPrefix + "nope", "other"]
        #expect(stale(strays, in: []).isEmpty)
    }

    @Test func theOpenAndDatedTasksAreFoundAtAnyDepthWhateverTheirMoment() {
        let deep = TaskItem(title: "deep", due: DueFixture.due(2020, 1, 1))
        let doneChild = TaskItem(title: "done", isDone: true, due: DueFixture.due(2026, 12, 9))
        let child = TaskItem(title: "child", children: [deep, doneChild])
        let parent = TaskItem(title: "parent", due: DueFixture.due(2026, 12, 9, 8), children: [child])
        let finished = TaskItem(title: "finished", isDone: true, due: DueFixture.due(2026, 12, 9))
        #expect(TaskReminders.openDueTaskIDs(in: [parent, finished]) == [parent.id, deep.id])
        #expect(TaskReminders.openDueTaskIDs(in: []).isEmpty)
    }
}
