import Foundation
import TaskBarCore
import UserNotifications

/// `--task-reminders`: what the due dates in a tasks file would schedule, worked out by the same
/// code the app runs, and printed. It reads the file and never writes it. With `--center` it also
/// asks the system what is pending (it never asks for permission), and with `--check-center` it
/// schedules one reminder for tomorrow under a name of its own, reads it back, and removes it.
enum TaskRemindersCommand: Sendable {
    case run(TaskRemindersOptions)
    /// A flag that is ours but was given wrong. Reported instead of falling through to the GUI.
    case usageError(String)

    static let flag = "--task-reminders"

    static func parse(options: [String]) -> TaskRemindersCommand {
        func value(_ flag: String) -> String? {
            guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1),
                  !options[index + 1].hasPrefix("--")
            else { return nil }
            return options[index + 1]
        }
        var parsed = TaskRemindersOptions()
        if options.contains("--file") {
            guard let path = value("--file") else { return .usageError("--file takes the path of a tasks.json.") }
            parsed.file = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        if options.contains("--now") {
            guard let text = value("--now"), let moment = TaskDue(storedText: text), moment.hasTime,
                  let date = moment.date(in: .current)
            else { return .usageError("--now takes a date and time such as 2026-12-01T08:30, in this Mac's time zone.") }
            parsed.now = date
        }
        if options.contains("--all-day-at") {
            let parts = (value("--all-day-at") ?? "").split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else {
                return .usageError("--all-day-at takes a time such as 09:00.")
            }
            parsed.allDayMinute = parts[0] * 60 + parts[1]
        }
        parsed.isQuiet = options.contains("--quiet")
        parsed.readsCenter = options.contains("--center")
        parsed.checksCenter = options.contains("--check-center")
        return .run(parsed)
    }
}

struct TaskRemindersOptions: Sendable {
    /// The tasks file to read. Nil is the app's own, which is the one it keeps the person's tasks in:
    /// pass `--file` (or set `TASKBAR_DATA_DIR`) to try it on a copy.
    var file: URL?
    var now = Date()
    var allDayMinute = TaskReminderSettings.defaultAllDayMinute
    var isQuiet = false
    var readsCenter = false
    var checksCenter = false
}

@MainActor
enum TaskReminderReports {
    static func run(_ command: TaskRemindersCommand) async throws {
        switch command {
        case .usageError(let message):
            throw DeveloperUsageError(message: message)
        case .run(let options):
            try await report(options)
        }
    }

    private static func report(_ options: TaskRemindersOptions) async throws {
        let url = options.file ?? AppPaths.live().tasksFile
        // `load`, not `loadOrRecover`: a file that cannot be read is reported and left where it is.
        guard let document = try JSONFileStore<TaskDocument>(url: url).load() else {
            throw DeveloperUsageError(message: "No tasks file at \(url.path).")
        }
        let calendar = Calendar.current
        let locale = Locale.current
        let settings = TaskReminderSettings(isEnabled: true, allDayMinute: options.allDayMinute)

        let wanted = TaskReminders.wanted(
            in: document.tasks, settings: settings, now: options.now, calendar: calendar, isQuiet: options.isQuiet
        )
        let all = TaskTree.flatten(document.tasks).map(\.item)
        let dated = all.filter { $0.due != nil }
        let done = dated.filter(\.isDone).count
        let current = TaskDue.current(at: options.now, calendar: calendar)
        let passed = dated.filter { task in
            guard !task.isDone, let due = task.due else { return false }
            let fire = due.hasTime ? due : due.settingTime(options.allDayMinute)
            return !(fire.dayNumber > current.dayNumber
                || (fire.dayNumber == current.dayNumber && (fire.minuteOfDay ?? 0) > (current.minuteOfDay ?? 0)))
        }.count
        let held = dated.count - done - passed - wanted.count

        print("tasks file:  \(url.path)")
        print("now:         \(options.now.formatted(date: .abbreviated, time: .shortened)) (\(calendar.timeZone.identifier))")
        print("all-day at:  \(TaskDueLabel.timeText(minuteOfDay: options.allDayMinute, locale: locale))")
        print("delivery:    \(options.isQuiet ? "quiet (a meeting is being recorded)" : "banner and sound")")
        print("tasks:       \(all.count), \(dated.count) with a due date (\(done) done, \(passed) already past, \(max(held, 0)) over the limit of \(TaskReminders.maximumScheduled))")
        print("")
        print("would be scheduled (\(wanted.count), nearest first):")
        for reminder in wanted {
            let request = TaskReminderScheduler.previewRequest(for: reminder, calendar: calendar)
            let system = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
            let ours = reminder.fire.date(in: calendar.timeZone)
            let agreement = system.flatMap { s in ours.map { abs(s.timeIntervalSince($0)) < 1 } }
            let instant = system.map { $0.formatted(.iso8601) } ?? "nothing"
            let verdict = agreement == true ? "system agrees: \(instant)" : "SYSTEM SAYS \(instant)"
            let kind = reminder.isAllDay ? "all day" : "at a time"
            print("  \(reminder.fire.storedText)  \(kind)  \"\(reminder.title)\"  [\(verdict)]")
        }
        if wanted.isEmpty { print("  nothing") }

        if options.readsCenter || options.checksCenter {
            guard AppBundle.isBundled else {
                throw DeveloperUsageError(message: "--center and --check-center need the bundled app: run it with `open -W -n TaskBar.app --args ...`.")
            }
            print("")
            try await readCenter(wanted: wanted, tasks: document.tasks, calendar: calendar, checks: options.checksCenter)
        }
    }

    private static func readCenter(wanted: [TaskReminder], tasks: [TaskItem], calendar: Calendar, checks: Bool) async throws {
        let status = await TaskReminderScheduler.currentAuthorizationStatus()
        print("notifications:   \(statusName(status)) (read, never asked)")
        let pending = await TaskReminderScheduler.pendingTaskReminders(calendar: calendar)
        print("pending task reminders held by the system: \(pending.count)")
        let plan = TaskReminders.plan(wanted: wanted, pending: pending)
        print("plan against them: add \(plan.add.count), remove \(plan.removeIdentifiers.count)")
        // Counts only: nothing is removed here.
        let delivered = await TaskReminderScheduler.deliveredTaskReminderIdentifiers()
        let stale = TaskReminders.staleDelivered(
            identifiers: delivered, openDue: TaskReminders.openDueTaskIDs(in: tasks), wanted: wanted
        )
        print("task reminders in Notification Center: \(delivered.count), \(stale.count) of them stale for these tasks")

        guard checks else { return }
        // Scheduling does not need permission (delivery does, and this never asks for it), so the
        // round trip is checked either way. The probe is removed before the command ends.
        // One reminder for tomorrow, named so that nothing of the person's can collide with it.
        let tomorrow = TaskDueShortcut.tomorrow.day(from: TaskDue.current(at: Date(), calendar: calendar))
            .settingTime(9 * 60 + 41)
        let probe = TaskReminder(
            taskID: UUID(), title: "TaskBar check, please ignore", fire: tomorrow, isAllDay: false, isQuiet: false
        )
        let center = UNUserNotificationCenter.current()
        try await center.add(TaskReminderScheduler.previewRequest(for: probe, calendar: calendar))
        let after = await TaskReminderScheduler.pendingTaskReminders(calendar: calendar)
        let readBack = after.first { $0.identifier == probe.identifier }?.reminder
        print("check:           scheduled \(probe.identifier)")
        print("                 read back \(readBack == probe ? "identical" : "DIFFERENT: \(String(describing: readBack))")")
        print("                 pending count \(pending.count) -> \(after.count)")
        let replan = TaskReminders.plan(wanted: [probe], pending: after.filter { $0.identifier == probe.identifier })
        print("                 plan for an unchanged reminder: \(replan.isEmpty ? "nothing to do" : "NOT EMPTY")")
        center.removePendingNotificationRequests(withIdentifiers: [probe.identifier])
        let gone = await TaskReminderScheduler.pendingTaskReminders(calendar: calendar)
        print("                 removed, pending count \(gone.count)\(gone.contains { $0.identifier == probe.identifier } ? " (STILL THERE)" : "")")
    }

    private static func statusName(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: "not asked yet"
        case .denied: "denied"
        case .authorized: "allowed"
        case .provisional: "provisional"
        default: "other (\(status.rawValue))"
        }
    }
}
