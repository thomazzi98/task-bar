import AppKit
import TaskBarCore
import UserNotifications

/// Keeps the system's scheduled notifications in step with the tasks that have a due date.
///
/// Nothing here polls or keeps a timer. A reminder is a `UNCalendarNotificationTrigger`, so the
/// system holds it and delivers it, with TaskBar running or not (what the system does for a quit
/// app is its own: TaskBar cannot wake a sleeping Mac or deliver on one that is off). This class only
/// reconciles: once at launch, and after a change to the tasks, to the settings, to what the
/// notifications may do while a meeting is recorded, to what the system allows, and when a reminder
/// was delivered (the next one past the limit is then the nearest). Each of those is an event the
/// person or the system causes, never a timer. What to add and remove is worked out by
/// `TaskReminders.plan`, which is tested; this class reads the schedule and carries the plan out.
@MainActor
final class TaskReminderScheduler {
    private let tasks: TasksViewModel
    private let settings: SettingsStore
    private let notifier: Notifier
    private let appState: AppState
    private let responder = TaskReminderResponder()

    /// Shows the popover on a task. Set by the app environment.
    var onOpenTask: (UUID) -> Void = { _ in }

    /// What reminders are worked out from: the ones the tasks want, and which tasks are open and
    /// dated, since a reminder already delivered stops being true when its task is not.
    private struct Wanted: Equatable {
        var reminders: [TaskReminder]
        var openDue: Set<UUID>
    }

    /// What the last reconciliation worked out, to tell a change that matters to the reminders (a
    /// title, a date, a done box) from one that does not (a word typed in the notes). Nil when that
    /// reconciliation could not schedule everything it was asked to, so the next change tries again.
    private var lastWanted: Wanted?
    private var lastSettings = TaskReminderSettings()
    private var lastTabIsShown = true
    private var lastWasQuiet = false
    private var debounce: Task<Void, Never>?
    private var allowsPromptNextTime = false
    private var isReconciling = false
    private var reconcileAgain = false

    /// A short pause after a change, so typing a title does not reconcile on every key.
    private static let settleDelay: Duration = .milliseconds(300)

    init(tasks: TasksViewModel, settings: SettingsStore, notifier: Notifier, appState: AppState) {
        self.tasks = tasks
        self.settings = settings
        self.notifier = notifier
        self.appState = appState
    }

    // MARK: Lifecycle

    /// Connects the scheduler and reconciles once. It never asks for permission: that waits for the
    /// first due date the person sets.
    func start() {
        guard notifier.isSupported else {
            tasks.reminderAvailability = .unsupported
            return
        }
        responder.open = { [weak self] id in self?.onOpenTask(id) }
        responder.delivered = { [weak self] in self?.reminderDelivered() }
        // The system wants the delegate before launch finishes: a click on a reminder is what starts
        // the app when it was not running.
        UNUserNotificationCenter.current().delegate = responder

        lastSettings = settings.taskReminderSettings
        lastTabIsShown = settings.isEnabled(.tasks)
        lastWasQuiet = !notifier.policy.remindersAreLoud
        lastWanted = wantedNow()
        tasks.onChange = { [weak self] in self?.tasksChanged() }
        tasks.onDueDateChosen = { [weak self] in self?.dueDateChosen() }
        tasks.refreshReminderAvailability = { [weak self] in
            Task { @MainActor in await self?.readAvailability() }
        }
        watchPopover()
        Task { await reconcile() }
    }

    /// A task, its date, its title or its done box may have changed.
    private func tasksChanged() {
        let current = wantedNow()
        guard current != lastWanted else { return }
        lastWanted = current
        // Not a moment to ask for permission: a date can arrive with a task that was not made in Tasks
        // (a meeting's action items). Only a date the person picks does (`dueDateChosen`).
        schedule(allowingPrompt: false)
    }

    /// The person set a due date in Tasks: the one thing that asks the system for permission, the
    /// first time, because it is what they would expect a reminder from.
    private func dueDateChosen() {
        schedule(allowingPrompt: true)
    }

    /// The reminder switch, the all-day time or the Tasks tab changed in Settings.
    func settingsChanged() {
        let current = settings.taskReminderSettings
        let tabIsShown = settings.isEnabled(.tasks)
        guard current != lastSettings || tabIsShown != lastTabIsShown else { return }
        let turnedOn = current.isEnabled && !lastSettings.isEnabled
        lastSettings = current
        lastTabIsShown = tabIsShown
        lastWanted = wantedNow()
        schedule(allowingPrompt: turnedOn)
    }

    /// What the notifications may do changed (a meeting started or ended): scheduled ones keep the
    /// delivery they were given, so they are scheduled again, quiet during the meeting and loud after.
    /// The task is returned for the one caller that has to wait for it, the app quitting.
    @discardableResult
    func policyChanged() -> Task<Void, Never> {
        let isQuiet = !notifier.policy.remindersAreLoud
        guard isQuiet != lastWasQuiet, notifier.isSupported else { return Task {} }
        lastWasQuiet = isQuiet
        lastWanted = wantedNow()
        debounce?.cancel()
        return Task { await reconcile() }
    }

    /// One of the reminders was delivered, or clicked. The system holds at most `maximumScheduled`
    /// of them for tasks, so the nearest one past that limit is only scheduled now that room is made,
    /// and what the system stopped holding is worked out again from what is left. This is the one place
    /// the app is told, so it also stands for a delivery nobody saw (the notification of a running
    /// app that is not in front is not reported here: the popover being shown catches up too).
    private func reminderDelivered() {
        lastWanted = wantedNow()
        schedule(allowingPrompt: false)
    }

    /// Notifications may be allowed in System Settings while the app runs, and a reminder may arrive
    /// while nobody looks. Both are caught up with when the popover is next shown: the system's side is
    /// read once and reconciled, which does nothing when it already matches. A person who has no dated
    /// task has nothing to catch up with.
    private func watchPopover() {
        withObservationTracking {
            _ = appState.isPanelVisible
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.appState.isPanelVisible, !TaskReminders.openDueTaskIDs(in: self.tasks.tasks).isEmpty {
                    await self.readAvailability()
                }
                self.watchPopover()
            }
        }
    }

    // MARK: Scheduling

    /// What the person chose, with the Tasks tab: reminders belong to a tab the person can turn off,
    /// and a tab that is off reminds of nothing.
    private var reminderSettings: TaskReminderSettings {
        var current = settings.taskReminderSettings
        if !settings.isEnabled(.tasks) { current.isEnabled = false }
        return current
    }

    private func wanted(in items: [TaskItem]) -> [TaskReminder] {
        TaskReminders.wanted(
            in: items,
            settings: reminderSettings,
            now: Date(),
            calendar: .current,
            isQuiet: !notifier.policy.remindersAreLoud
        )
    }

    private func wantedNow() -> Wanted {
        let items = tasks.tasks
        return Wanted(reminders: wanted(in: items), openDue: TaskReminders.openDueTaskIDs(in: items))
    }

    private func schedule(allowingPrompt: Bool) {
        allowsPromptNextTime = allowsPromptNextTime || allowingPrompt
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else { return }
            await self?.reconcile()
        }
    }

    /// One reconciliation at a time. A change that arrives during one asks for another when it ends.
    private func reconcile() async {
        guard notifier.isSupported else { return }
        if isReconciling {
            reconcileAgain = true
            return
        }
        isReconciling = true
        defer { isReconciling = false }
        repeat {
            reconcileAgain = false
            let mayAsk = allowsPromptNextTime
            allowsPromptNextTime = false
            await reconcileOnce(mayAsk: mayAsk)
        } while reconcileAgain
    }

    private func reconcileOnce(mayAsk: Bool) async {
        let items = tasks.tasks
        let reminders = wanted(in: items)
        var status = await Self.authorizationStatus()
        if status == .notDetermined, mayAsk, !reminders.isEmpty {
            // The popover stays open for the system's prompt, which would otherwise close it.
            let granted = await appState.holdingOpen { await notifier.requestAuthorization() }
            status = granted ? .authorized : .denied
        }
        publish(status)
        guard status == .authorized || status == .provisional else { return }

        let calendar = Calendar.current
        let pending = await Self.pendingReminders(calendar: calendar)
        let plan = TaskReminders.plan(wanted: reminders, pending: pending)
        // A reminder that was delivered is not pending any more, so the plan never names it: what is
        // in Notification Center is asked for on its own.
        let stale = TaskReminders.staleDelivered(
            identifiers: await Self.deliveredIdentifiers(),
            openDue: TaskReminders.openDueTaskIDs(in: items),
            wanted: reminders
        )
        guard !plan.isEmpty || !stale.isEmpty else { return }

        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: plan.removeIdentifiers)
        center.removeDeliveredNotifications(withIdentifiers: stale)
        var failed = 0
        for reminder in plan.add {
            do {
                try await center.add(Self.request(for: reminder, calendar: calendar))
            } catch {
                failed += 1
                Log.app.error("scheduling a task reminder failed: \(Log.describe(error), privacy: .public)")
            }
        }
        // What could not be scheduled is not done: the next reconciliation is not skipped as a repeat.
        if failed > 0 { lastWanted = nil }
        Log.app.info("task reminders: \(plan.add.count - failed) scheduled, \(failed) failed, \(plan.removeIdentifiers.count) removed, \(stale.count) delivered cleared")
    }

    // MARK: Authorization

    /// Reads what the system allows, for the due row to say. It never asks. When notifications are
    /// allowed it also reconciles, which is how reminders get scheduled after the person allowed
    /// them later in System Settings: nothing else tells the app, and the row would otherwise say
    /// "Reminder" for a date nothing is scheduled for. Reconciling again is harmless when the system
    /// already holds what the tasks want.
    private func readAvailability() async {
        guard notifier.isSupported else { return }
        let status = await Self.authorizationStatus()
        publish(status)
        if status == .authorized || status == .provisional { await reconcile() }
    }

    private func publish(_ status: UNAuthorizationStatus) {
        let availability: TaskReminderAvailability = switch status {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
        if tasks.reminderAvailability != availability { tasks.reminderAvailability = availability }
    }

    private nonisolated static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    // MARK: The system's side

    private static func request(for reminder: TaskReminder, calendar: Calendar) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body(locale: .current)
        // Only to read the reminder back (see `pendingReminders`); the notification shows none of it.
        content.userInfo = [TaskReminderResponder.allDayKey: reminder.isAllDay]
        // During a meeting a reminder waits in Notification Center, without a banner or a sound.
        content.sound = reminder.isQuiet ? nil : .default
        content.interruptionLevel = reminder.isQuiet ? .passive : .active
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: reminder.triggerComponents(in: calendar), repeats: false
        )
        return UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger)
    }

    /// What the system holds for tasks. A request this version cannot read (another version's, or a
    /// damaged one) is listed without its reminder, so it is replaced and not trusted.
    private nonisolated static func pendingReminders(calendar: Calendar) async -> [PendingTaskReminder] {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
                let reminders = requests.compactMap { request -> PendingTaskReminder? in
                    guard request.identifier.hasPrefix(TaskReminders.identifierPrefix) else { return nil }
                    return PendingTaskReminder(
                        identifier: request.identifier,
                        reminder: reminder(from: request, calendar: calendar)
                    )
                }
                continuation.resume(returning: reminders)
            }
        }
    }

    /// The identifiers of what is in Notification Center, which the system keeps until the person
    /// clears it. Only the identifiers leave the system's callback: nothing of the content is read.
    private nonisolated static func deliveredIdentifiers() async -> [String] {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
                continuation.resume(returning: notifications.map(\.request.identifier))
            }
        }
    }

    private nonisolated static func reminder(from request: UNNotificationRequest, calendar: Calendar) -> TaskReminder? {
        guard let taskID = TaskReminders.taskID(fromIdentifier: request.identifier),
              let trigger = request.trigger as? UNCalendarNotificationTrigger,
              let fire = TaskReminder.fire(from: trigger.dateComponents, calendar: calendar)
        else { return nil }
        let reminder = TaskReminder(
            taskID: taskID,
            title: request.content.title,
            fire: fire,
            isAllDay: request.content.userInfo[TaskReminderResponder.allDayKey] as? Bool ?? false,
            isQuiet: request.content.interruptionLevel == .passive
        )
        // One scheduled with other words under the title (an earlier version said "Due now", and the
        // clock may have changed from 12 to 24 hours since) is not what would be scheduled now.
        guard request.content.body == reminder.body(locale: .current) else { return nil }
        return reminder
    }

    // MARK: For the developer command

    /// The request the app would schedule for `reminder`, so a command can print what the system
    /// would be given without scheduling anything.
    static func previewRequest(for reminder: TaskReminder, calendar: Calendar) -> UNNotificationRequest {
        request(for: reminder, calendar: calendar)
    }

    static func pendingTaskReminders(calendar: Calendar) async -> [PendingTaskReminder] {
        await pendingReminders(calendar: calendar)
    }

    static func currentAuthorizationStatus() async -> UNAuthorizationStatus {
        await authorizationStatus()
    }

    /// The identifiers of the task reminders in Notification Center.
    static func deliveredTaskReminderIdentifiers() async -> [String] {
        await deliveredIdentifiers().filter { $0.hasPrefix(TaskReminders.identifierPrefix) }
    }
}

/// Receives what the system tells the app about its notifications: a reminder arriving while the
/// popover is the active window, and the person clicking one.
final class TaskReminderResponder: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let allDayKey = "allDay"

    /// Opens a task. Called on the main actor.
    @MainActor var open: (UUID) -> Void = { _ in }
    /// A reminder of a task was delivered or answered, so the schedule has more room. Called on the
    /// main actor.
    @MainActor var delivered: () -> Void = {}

    /// A reminder is shown even while TaskBar is the active app (the popover open): without this the
    /// system holds back a notification of the app in front. Everything else of ours keeps what it
    /// had, which is not being shown then.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let request = notification.request
        guard TaskReminders.taskID(fromIdentifier: request.identifier) != nil else {
            completionHandler([])
            return
        }
        completionHandler(request.content.interruptionLevel == .passive ? [.list] : [.banner, .list, .sound])
        Task { @MainActor in self.delivered() }
    }

    /// Clicking a reminder opens the popover on its task.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        guard let id = TaskReminders.taskID(fromIdentifier: response.notification.request.identifier) else { return }
        let opens = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        Task { @MainActor in
            if opens { self.open(id) }
            self.delivered()
        }
    }
}
