import Foundation

/// What the person chose about reminders for due tasks (Settings).
public struct TaskReminderSettings: Equatable, Sendable {
    /// 09:00. The time a task due on a day, with no time, reminds at.
    public static let defaultAllDayMinute = 9 * 60

    /// "Remind me of due tasks". It sends nothing anywhere: the reminders are notifications the
    /// system delivers on this Mac.
    public var isEnabled: Bool
    /// Minutes after midnight, for a task that has a day and no time.
    public var allDayMinute: Int

    public init(isEnabled: Bool = true, allDayMinute: Int = defaultAllDayMinute) {
        self.isEnabled = isEnabled
        self.allDayMinute = min(max(allDayMinute, 0), TaskDue.minutesPerDay - 1)
    }

    /// The times Settings offers for `allDayMinute`: every hour from 06:00 to 22:00, plus the stored
    /// value when it is none of them (a preference written by hand), so the menu never shows a blank.
    public static func allDayChoices(including current: Int) -> [Int] {
        var choices = Array(stride(from: 6 * 60, through: 22 * 60, by: 60))
        if !choices.contains(current) {
            choices.append(current)
            choices.sort()
        }
        return choices
    }
}

/// One notification a due task wants: what it says and when it fires. Everything in it is what the
/// system is given, so two of them are equal exactly when scheduling one makes the other redundant.
public struct TaskReminder: Hashable, Sendable {
    public var taskID: UUID
    /// The task's title, and nothing else of the person's text: not its notes, not its parents.
    public var title: String
    /// The wall-clock minute it fires at, always with a time.
    public var fire: TaskDue
    /// The task has a day and no time: it fires at the time chosen in Settings and says "today".
    public var isAllDay: Bool
    /// Delivered without a banner or a sound, because a meeting is being recorded.
    public var isQuiet: Bool

    public init(taskID: UUID, title: String, fire: TaskDue, isAllDay: Bool, isQuiet: Bool) {
        self.taskID = taskID
        self.title = title
        self.fire = fire
        self.isAllDay = isAllDay
        self.isQuiet = isQuiet
    }

    /// Derived from the task, so a task has at most one pending reminder and scheduling it again
    /// replaces the old one.
    public var identifier: String { TaskReminders.identifier(for: taskID) }

    /// What the notification says under the title: the time for a task that has one, "today" for one
    /// that has only a day. Never "now": the system delivers a reminder late when the Mac was asleep
    /// or off at that minute, and a notification that says "now" two hours after the time is false.
    /// The same words whatever else the task holds. The time is written as `locale` writes it.
    public func body(locale: Locale) -> String {
        guard !isAllDay else { return "Due today" }
        return "Due at " + TaskDueLabel.timeText(minuteOfDay: fire.minuteOfDay ?? 0, locale: locale)
    }

    /// The fields the system matches the trigger against, in the calendar the Mac displays. No time
    /// zone is attached, so a reminder set for 15:00 is delivered at 15:00 wherever the Mac is.
    public func triggerComponents(in calendar: Calendar) -> DateComponents {
        guard let date = fire.date(in: calendar.timeZone) else {
            return DateComponents(year: fire.year, month: fire.month, day: fire.day,
                                  hour: (fire.minuteOfDay ?? 0) / 60, minute: (fire.minuteOfDay ?? 0) % 60)
        }
        // The Gregorian fields need no era. Another calendar (Japanese, Buddhist) counts its years
        // from one, so it is sent along.
        var fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]
        if calendar.identifier != .gregorian { fields.insert(.era) }
        return calendar.dateComponents(fields, from: date)
    }

    /// The moment a trigger's fields mean, read back in the same calendar. Nil when they do not name one.
    public static func fire(from components: DateComponents, calendar: Calendar) -> TaskDue? {
        var plain = components
        plain.calendar = nil
        plain.timeZone = nil
        guard let date = calendar.date(from: plain) else { return nil }
        return TaskDue.current(at: date, calendar: calendar)
    }
}

/// A reminder the system already holds for TaskBar, read back from its pending requests.
public struct PendingTaskReminder: Equatable, Sendable {
    public var identifier: String
    /// What it was scheduled with, or nil when the request is not one this version can read, which
    /// is then replaced rather than trusted.
    public var reminder: TaskReminder?

    public init(identifier: String, reminder: TaskReminder?) {
        self.identifier = identifier
        self.reminder = reminder
    }
}

/// What to change in the system's schedule so that it matches the tasks.
public struct TaskReminderPlan: Equatable, Sendable {
    /// To schedule. One with the identifier of a pending request replaces it.
    public var add: [TaskReminder]
    /// Identifiers to remove: pending reminders whose task is gone, done, or has no date any more.
    public var removeIdentifiers: [String]

    public var isEmpty: Bool { add.isEmpty && removeIdentifiers.isEmpty }
}

/// The rules for which due tasks remind the person, and the reconciliation of that with what is
/// scheduled. Pure: the app gives it the tasks and the pending requests and carries out the plan.
public enum TaskReminders {
    /// Every identifier TaskBar schedules for a task starts with this, which is what tells them
    /// from the calendar's and the agents'.
    public static let identifierPrefix = "taskbar.task."

    /// The most reminders scheduled at once. The system keeps at most 64 pending notifications for an
    /// app, and which are dropped past that is its choice. The agenda's event reminders count against
    /// the same 64, so tasks take 48 and leave the rest to them. The nearest 48 are scheduled; the
    /// others are scheduled by the next reconciliation, which every change to the tasks makes, and
    /// which also follows a reminder being delivered.
    public static let maximumScheduled = 48

    public static func identifier(for taskID: UUID) -> String {
        identifierPrefix + taskID.uuidString
    }

    public static func taskID(fromIdentifier identifier: String) -> UUID? {
        guard identifier.hasPrefix(identifierPrefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(identifierPrefix.count)))
    }

    /// The reminders the tasks want, nearest first. A task reminds when it is open, has a due date,
    /// reminders are on, and the moment is still ahead: one that has passed is not delivered late.
    public static func wanted(
        in tasks: [TaskItem],
        settings: TaskReminderSettings,
        now: Date,
        calendar: Calendar,
        isQuiet: Bool = false,
        limit: Int = maximumScheduled
    ) -> [TaskReminder] {
        guard settings.isEnabled else { return [] }
        let current = TaskDue.current(at: now, calendar: calendar)
        var found: [TaskReminder] = []

        func visit(_ items: [TaskItem]) {
            for item in items {
                if !item.isDone, let due = item.due {
                    let fire = due.hasTime ? due : due.settingTime(settings.allDayMinute)
                    if isAhead(fire, of: current) {
                        found.append(TaskReminder(
                            taskID: item.id, title: notificationTitle(of: item), fire: fire,
                            isAllDay: !due.hasTime, isQuiet: isQuiet
                        ))
                    }
                }
                visit(item.children)
            }
        }
        visit(tasks)

        found.sort { lhs, rhs in
            if lhs.fire != rhs.fire { return isEarlier(lhs.fire, rhs.fire) }
            return lhs.identifier < rhs.identifier
        }
        return Array(found.prefix(max(limit, 0)))
    }

    /// What has to be added and removed so the schedule holds `wanted` and nothing else of TaskBar's.
    public static func plan(wanted: [TaskReminder], pending: [PendingTaskReminder]) -> TaskReminderPlan {
        let wantedIDs = Set(wanted.map(\.identifier))
        var held: [String: TaskReminder?] = [:]
        for entry in pending { held[entry.identifier] = entry.reminder }

        let add = wanted.filter { reminder in
            guard let existing = held[reminder.identifier] else { return true }
            return existing != reminder
        }
        let remove = pending.map(\.identifier).filter { !wantedIDs.contains($0) }
        return TaskReminderPlan(add: add, removeIdentifiers: Array(Set(remove)).sorted())
    }

    /// The tasks that are open and have a due date, at any depth, whether or not the moment is still
    /// ahead. A reminder that was delivered was for one of them, and stays true while the task is one.
    public static func openDueTaskIDs(in tasks: [TaskItem]) -> Set<UUID> {
        var ids: Set<UUID> = []
        func visit(_ items: [TaskItem]) {
            for item in items {
                if !item.isDone, item.due != nil { ids.insert(item.id) }
                visit(item.children)
            }
        }
        visit(tasks)
        return ids
    }

    /// Which of the reminders already delivered (in Notification Center) no longer say what is true,
    /// so they can be taken away: the task was done, deleted or lost its date, or was moved to a later
    /// moment and has a new reminder coming. A delivered reminder of a task that is open and whose
    /// moment has passed is left, which is the case of a reminder that just arrived. Identifiers that
    /// are not a task reminder's are never returned.
    ///
    /// The pending requests are not where to look for these: a reminder that was delivered is no
    /// longer pending, so the plan's removals never name it.
    public static func staleDelivered(
        identifiers: [String],
        openDue: Set<UUID>,
        wanted: [TaskReminder]
    ) -> [String] {
        let comingAgain = Set(wanted.map(\.taskID))
        return identifiers.filter { identifier in
            guard let taskID = taskID(fromIdentifier: identifier) else { return false }
            return !openDue.contains(taskID) || comingAgain.contains(taskID)
        }
    }

    // MARK: Private

    private static func isAhead(_ fire: TaskDue, of current: TaskDue) -> Bool {
        if fire.dayNumber != current.dayNumber { return fire.dayNumber > current.dayNumber }
        return (fire.minuteOfDay ?? 0) > (current.minuteOfDay ?? 0)
    }

    private static func isEarlier(_ lhs: TaskDue, _ rhs: TaskDue) -> Bool {
        if lhs.dayNumber != rhs.dayNumber { return lhs.dayNumber < rhs.dayNumber }
        return (lhs.minuteOfDay ?? 0) < (rhs.minuteOfDay ?? 0)
    }

    private static let longestTitle = 140

    /// The title without its `#tags`, cut to a length a banner can show. An empty one is named, so
    /// the notification is never blank.
    private static func notificationTitle(of item: TaskItem) -> String {
        let title = item.titleWithoutTags.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "A task" }
        guard title.count > longestTitle else { return title }
        return String(title.prefix(longestTitle - 1)) + "\u{2026}"
    }
}

/// Whether the system will deliver TaskBar's notifications, as far as the due row is concerned.
public enum TaskReminderAvailability: Equatable, Sendable {
    /// Not running as an app (a build started from a terminal): there are no notifications to give.
    case unsupported
    /// "Remind me of due tasks" is off in Settings.
    case off
    /// Notifications have not been asked for yet. The first due date set asks.
    case notAsked
    case allowed
    /// Refused in System Settings, or by the person at the prompt.
    case denied
}

/// The line under a task's due row that says what will happen about the reminder, in plain words.
public struct TaskReminderNote: Equatable, Sendable {
    public var text: String
    /// Something stops the reminder, and the person can do something about it.
    public var isProblem: Bool
    /// The text asks the person to open System Settings, so the row offers a button for it.
    public var offersSystemSettings: Bool

    public static func make(
        for due: TaskDue,
        isDone: Bool,
        availability: TaskReminderAvailability,
        settings: TaskReminderSettings,
        now: Date,
        calendar: Calendar,
        locale: Locale
    ) -> TaskReminderNote? {
        guard !isDone else { return nil }
        switch availability {
        case .off:
            return TaskReminderNote(text: "Reminders are off. Turn them on in TaskBar's settings.", isProblem: false, offersSystemSettings: false)
        case .unsupported:
            return TaskReminderNote(text: "Reminders need TaskBar to run as an app.", isProblem: false, offersSystemSettings: false)
        case .denied:
            return TaskReminderNote(
                text: "Reminders are off for TaskBar in System Settings, so nothing will tell you when this is due.",
                isProblem: true, offersSystemSettings: true
            )
        case .notAsked, .allowed:
            let fire = due.hasTime ? due : due.settingTime(settings.allDayMinute)
            let current = TaskDue.current(at: now, calendar: calendar)
            guard !fire.isBefore(current), fire != current else {
                return TaskReminderNote(text: "No reminder: that time has passed.", isProblem: false, offersSystemSettings: false)
            }
            // Only a date the person picks asks for permission. A task that arrived with one (the
            // action items of a meeting) has nothing scheduled until then, and the row says so.
            if availability == .notAsked {
                return TaskReminderNote(
                    text: "No reminder yet. TaskBar asks to send one when you pick the date here.",
                    isProblem: true, offersSystemSettings: false
                )
            }
            let when = TaskDueLabel.make(for: fire, isDone: true, now: now, calendar: calendar, locale: locale).text
            return TaskReminderNote(text: "Reminder: \(when)", isProblem: false, offersSystemSettings: false)
        }
    }
}
