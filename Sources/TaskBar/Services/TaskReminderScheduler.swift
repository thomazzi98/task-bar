import AppKit
import TaskBarCore
import UserNotifications

/// Keeps the system's scheduled notifications in step with the tasks that have a due date.
///
/// Nothing here polls or keeps a timer. A reminder is a `UNCalendarNotificationTrigger`, so the
/// system holds it and delivers it, with TaskBar running or not (what the system does for a quit
/// app is its own: TaskBar cannot wake a sleeping Mac or deliver on one that is off). This class only
/// reconciles: once at launch, and after a change to the tasks, to the settings or to what the
/// notifications may do while a meeting is recorded. What to add and remove is worked out by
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

    /// What the last reconciliation worked out, to tell a change that matters to the reminders (a
    /// title, a date, a done box) from one that does not (a word typed in the notes).
    private var lastWanted: [TaskReminder] = []
    private var lastSettings = TaskReminderSettings()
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
        // The system wants the delegate before launch finishes: a click on a reminder is what starts
        // the app when it was not running.
        UNUserNotificationCenter.current().delegate = responder

        lastSettings = settings.taskReminderSettings
        lastWasQuiet = !notifier.policy.remindersAreLoud
        lastWanted = wanted()
        tasks.onChange = { [weak self] in self?.tasksChanged() }
        tasks.refreshReminderAvailability = { [weak self] in
            Task { @MainActor in await self?.readAvailability() }
        }
        Task { await reconcile() }
    }

    /// A task, its date, its title or its done box may have changed.
    private func tasksChanged() {
        let reminders = wanted()
        guard reminders != lastWanted else { return }
        // A reminder that was not wanted before is the person setting a date: the moment to ask.
        let isNew = reminders.contains { !lastWanted.contains($0) }
        lastWanted = reminders
        schedule(allowingPrompt: isNew)
    }

    /// The reminder switch or the all-day time changed in Settings.
    func settingsChanged() {
        let current = settings.taskReminderSettings
        guard current != lastSettings else { return }
        let turnedOn = current.isEnabled && !lastSettings.isEnabled
        lastSettings = current
        lastWanted = wanted()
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
        lastWanted = wanted()
        debounce?.cancel()
        return Task { await reconcile() }
    }

    // MARK: Scheduling

    private func wanted() -> [TaskReminder] {
        TaskReminders.wanted(
            in: tasks.tasks,
            settings: settings.taskReminderSettings,
            now: Date(),
            calendar: .current,
            isQuiet: !notifier.policy.remindersAreLoud
        )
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
        let reminders = wanted()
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
        guard !plan.isEmpty else { return }

        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: plan.removeIdentifiers)
        for reminder in plan.add {
            do {
                try await center.add(Self.request(for: reminder, calendar: calendar))
            } catch {
                Log.app.error("scheduling a task reminder failed: \(Log.describe(error), privacy: .public)")
            }
        }
        Log.app.info("task reminders: \(plan.add.count) scheduled, \(plan.removeIdentifiers.count) removed")
    }

    // MARK: Authorization

    /// Reads what the system allows, for the due row to say. It never asks.
    private func readAvailability() async {
        guard notifier.isSupported else { return }
        publish(await Self.authorizationStatus())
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

    private nonisolated static func reminder(from request: UNNotificationRequest, calendar: Calendar) -> TaskReminder? {
        guard let taskID = TaskReminders.taskID(fromIdentifier: request.identifier),
              let trigger = request.trigger as? UNCalendarNotificationTrigger,
              let fire = TaskReminder.fire(from: trigger.dateComponents, calendar: calendar)
        else { return nil }
        return TaskReminder(
            taskID: taskID,
            title: request.content.title,
            fire: fire,
            isAllDay: request.content.userInfo[TaskReminderResponder.allDayKey] as? Bool ?? false,
            isQuiet: request.content.interruptionLevel == .passive
        )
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
}

/// Receives what the system tells the app about its notifications: a reminder arriving while the
/// popover is the active window, and the person clicking one.
final class TaskReminderResponder: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let allDayKey = "allDay"

    /// Opens a task. Called on the main actor.
    @MainActor var open: (UUID) -> Void = { _ in }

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
    }

    /// Clicking a reminder opens the popover on its task.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let id = TaskReminders.taskID(fromIdentifier: response.notification.request.identifier)
        else { return }
        Task { @MainActor in self.open(id) }
    }
}
