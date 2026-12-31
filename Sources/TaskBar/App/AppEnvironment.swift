import AppKit
import Observation
import SwiftUI
import TaskBarCore

/// The composition root: builds every model and service, wires them together, and owns the
/// app-level behaviour (keyboard shortcuts, Escape handling, lifecycle).
@MainActor
final class AppEnvironment {
    // MARK: Paths and settings

    let paths: AppPaths
    let settings: SettingsStore
    let appState = AppState()
    private let defaults: UserDefaults
    /// The agenda is read again, in the background, when a recording starts from one this old.
    private static let staleAgenda: TimeInterval = 60 * 60

    // MARK: Tabs

    let tasks: TasksViewModel
    let notes: NotesViewModel
    let links: LinksViewModel
    let agents: AgentsViewModel
    let usage: UsageViewModel
    let agenda: AgendaViewModel
    let system = SystemViewModel()
    let ports = PortsViewModel()
    let clipboard: ClipboardViewModel
    let peripherals = PeripheralsViewModel()
    let git: GitViewModel
    let ask = AssistantViewModel()
    let meetings: MeetingsViewModel
    let screenRecording: ScreenRecordingViewModel
    /// Showing the live meeting's answers on a phone, which is off until the person turns it on.
    let meetingRemote: MeetingRemoteViewModel
    /// What the meeting panel's views share with its window. Owned here so the snapshot renderer
    /// can set the panel's mode without a window.
    let meetingPanelModel = MeetingPanelModel()
    /// The share check and what the panel says about screen sharing.
    let shareGuard = ScreenShareGuard()

    // MARK: Services

    /// Whisper as a second pass over finished speech: what Settings shows and the one server behind it.
    let speechRefinement: SpeechRefinementModel
    let assistant: TextAssistant
    private let notifier = Notifier()
    private let taskReminders: TaskReminderScheduler
    private let hotKeys = HotKeyManager()
    private let clipboardMonitor: ClipboardMonitor
    private var statusItem: StatusItemController?
    private var meetingPanel: MeetingPanelController?
    private let meetingLifecycle = MeetingLifecycle()
    private let screenRecordingLifecycle = ScreenRecordingLifecycle()
    /// The icon that stops a screen recording. It exists only while one runs or is being finished.
    private let screenStopItem = ScreenRecordingStatusItem()
    /// The stop icon is where it can be seen. Assumed until the menu bar says it had no room.
    private var screenStopItemIsOnScreen = true
    private var agentBadge = BadgeState.none
    /// A meeting was saved and its tab has not been opened since.
    private var meetingSummaryUnseen = false
    private var previousMeetingPhase = MeetingPhase.idle
    private var knownSummariesReady = 0
    private var knownRecoveredMeetings = 0
    private var statusTimerTask: Task<Void, Never>?

    init(paths: AppPaths = .live(), defaults: UserDefaults = .standard) {
        self.paths = paths
        self.defaults = defaults
        settings = SettingsStore(defaults: defaults)
        tasks = TasksViewModel(store: JSONFileStore(url: paths.tasksFile))
        notes = NotesViewModel(store: JSONFileStore(url: paths.notesFile))
        links = LinksViewModel(store: JSONFileStore(url: paths.linksFile))
        agents = AgentsViewModel(paths: paths)
        usage = UsageViewModel(
            paths: paths,
            extraMeetingsRoots: [settings.meetingsDirectory(default: paths.meetingsDirectory)]
        )
        agenda = AgendaViewModel(service: CalendarService(), notifier: notifier, settings: settings)
        taskReminders = TaskReminderScheduler(tasks: tasks, settings: settings, notifier: notifier, appState: appState)
        clipboard = ClipboardViewModel(store: JSONFileStore(url: paths.clipboardFile))
        clipboardMonitor = ClipboardMonitor { [clipboard = self.clipboard] in clipboard.capture($0) }
        assistant = TextAssistant(settings: settings, appState: appState)
        git = GitViewModel(paths: paths, agents: agents)
        speechRefinement = SpeechRefinementModel(settings: settings, paths: paths)
        meetings = MeetingsViewModel(settings: settings, paths: paths, appState: appState)
        meetings.speechRefinement = speechRefinement
        assistant.speechRefinement = speechRefinement
        screenRecording = ScreenRecordingViewModel(settings: settings, paths: paths, appState: appState)
        screenRecording.connect(to: meetings)
        // A field's microphone is the meeting's too: its button says so while the meeting listens.
        assistant.meetingState = { [meetings] in (meetings.phase, !meetings.isMicrophoneMuted) }
        meetingRemote = MeetingRemoteViewModel(meetings: meetings)
        meetings.preflight.configure(defaults: defaults)
        meetings.hints.configure(defaults: defaults)
        meetings.screenshotProvider = { try await ScreenCapturer.captureForAssistant().jpeg }
        meetings.calendarEventInProgress = { [agenda] now in
            // Chosen from the loaded events by the rule the Record pill uses (from five minutes before
            // a call), and not from the strip's "next event", which is only worked out when the popover
            // is shown or the calendar changes: after a morning without opening it, it is the ten
            // o'clock event, and a call at two would be named by the time.
            defer {
                // A list that old may have missed a change; read it again for the next start, without
                // making this one wait.
                if now.timeIntervalSince(agenda.clock) > Self.staleAgenda {
                    Task { @MainActor in agenda.reload() }
                }
            }
            guard let event = AgendaEvent.eventToRecord(in: agenda.events, at: now) else { return nil }
            return MeetingCalendarEvent(id: event.id, title: event.title, start: event.start, end: event.end)
        }
    }

    /// The board window's content, with what its cards and notes editor read.
    func taskBoardView(boardID: UUID? = nil, selectedID: UUID? = nil) -> some View {
        TaskBoardView(boardID: boardID, selectedID: selectedID)
            .environment(appState)
            .environment(settings)
            .environment(tasks)
            .environment(assistant)
            .defaultAppStorage(defaults)
    }

    private lazy var taskBoard: TaskBoardWindowController = {
        let board = TaskBoardWindowController { [unowned self] in AnyView(taskBoardView()) }
        board.onEscape = { [weak self] in
            guard let assistant = self?.assistant, assistant.dictationState != .idle else { return false }
            assistant.stopDictation()
            return true
        }
        board.onCommandKey = { [weak self] key in
            key == "d" ? self?.assistant.toggleDictationInFocusedField() ?? false : false
        }
        board.onClose = { [weak self] in
            self?.assistant.stopDictation(inFieldsStartingWith: "board-")
            self?.tasks.flush()
        }
        return board
    }()

    func openTaskBoard() {
        statusItem?.hide()
        tasks.refreshNow()
        taskBoard.show()
    }

    /// The popover's content with every dependency injected.
    func rootView() -> some View {
        RootView()
            .environment(appState)
            .environment(settings)
            .environment(tasks)
            .environment(notes)
            .environment(links)
            .environment(agents)
            .environment(usage)
            .environment(agenda)
            .environment(system)
            .environment(ports)
            .environment(clipboard)
            .environment(peripherals)
            .environment(assistant)
            .environment(git)
            .environment(ask)
            .environment(meetings)
            .environment(meetingRemote)
            .environment(screenRecording)
            .environment(speechRefinement)
            .environment(\.appActions, actions)
            // View-level preferences (`@AppStorage`) share the injected store too.
            .defaultAppStorage(defaults)
    }

    /// The meeting panel's content, with the same environment as the popover's.
    func meetingPanelView() -> some View {
        MeetingPanelRootView()
            .environment(appState)
            .environment(settings)
            .environment(meetings)
            .environment(screenRecording)
            .environment(meetingRemote)
            .environment(meetingPanelModel)
            .environment(shareGuard)
            .environment(assistant)
            .defaultAppStorage(defaults)
    }

    // MARK: Lifecycle

    func start() {
        appState.selectedTab = settings.lastTab
        appState.systemSection = settings.lastSystemSection

        let controller = StatusItemController(appState: appState, settings: settings, content: rootView())
        controller.onEscape = { [weak self] in self?.handleEscape() ?? false }
        controller.onCommandKey = { [weak self] key in self?.handleCommandKey(key) ?? false }
        controller.onVisibilityChange = { [weak self] isVisible in self?.panelVisibilityChanged(isVisible) }
        controller.contextMenuProvider = { [weak self] in self?.makeContextMenu() ?? NSMenu() }
        controller.allowsKeyFocus = { [weak self] in self?.screenRecording.isPickerPresented != true }
        statusItem = controller

        let panel = MeetingPanelController(
            content: meetingPanelView(),
            model: meetingPanelModel,
            meetings: meetings,
            settings: settings,
            defaults: defaults,
            shareGuard: shareGuard
        )
        panel.onVisibilityChange = { [weak self] isVisible in
            self?.updateBackgroundActivity()
            // A title dictated on the Ready card is not dictated on once the panel is gone.
            if !isVisible { self?.assistant.stopDictation(inFieldsStartingWith: "meeting-ready-") }
        }
        panel.onInteraction = { [weak controller] in controller?.dismissForClickElsewhere() }
        panel.stopDictation = { [weak self] in
            guard let assistant = self?.assistant, assistant.dictationState != .idle else { return false }
            assistant.stopDictation()
            return true
        }
        panel.toggleDictationInFocusedField = { [weak self] in self?.assistant.toggleDictationInFocusedField() ?? false }
        panel.allowsKeyFocus = { [weak self] in self?.screenRecording.isPickerPresented != true }
        meetingPanel = panel
        meetings.panelPresenter = panel
        meetings.showPopover = { [weak controller] in controller?.show() }
        meetings.meetingsFolderDidChange = { [weak self] root in self?.usage.addMeetingsRoot(root) }

        agents.onBadgeChange = { [weak self] badge in
            self?.agentBadge = badge
            self?.refreshStatusItem()
        }
        agents.onAttentionNeeded = { [weak self] session in self?.notifyAttention(for: session) }
        agents.start()
        agenda.start()
        taskReminders.onOpenTask = { [weak self] id in self?.handle(.showTask(id)) }
        taskReminders.start()

        meetingLifecycle.start(meetings: meetings)
        // A meeting the last run left recording is found once, now, and not looked for again.
        meetings.recoverInterruptedMeetings()
        startScreenRecording()
        observeShortcutSettings()
        observeMeetingState()
        observeActivityInputs()
        observeSystemSection()
        observeClipboardSetting()
        observeTaskReminderSettings()
        Log.app.info("TaskBar \(AppBundle.version, privacy: .public) started, data at \(self.paths.supportDirectory.path, privacy: .public)")
    }

    /// Connects the screen recorder to what is around it: the stop icon, banners, the popover, the
    /// Mac's sleep and the app's quitting, and finishes what a crash left behind.
    private func startScreenRecording() {
        screenStopItem.onClick = { [weak self] in self?.screenRecording.toggle() }
        screenStopItem.onPauseToggle = { [weak self] in self?.screenRecording.togglePause() }
        screenStopItem.elapsed = { [weak self] in self?.screenRecording.elapsed() ?? 0 }
        screenRecording.onPhaseChange = { [weak self] phase in
            guard let self else { return }
            screenStopItem.update(for: phase)
            refreshStatusItem()
        }
        screenStopItem.onPlacement = { [weak self] isOnScreen in
            self?.screenStopItemIsOnScreen = isOnScreen
            self?.refreshStatusItem()
        }
        screenRecording.hidePopover = { [weak self] in self?.statusItem?.hide() }
        // Escape gives a countdown up from any app, and is only ours while it runs: a window that
        // took the keyboard to hear it would take focus from what the person is about to record.
        screenRecording.holdsEscapeForCountdown = { [weak self] holds in
            guard let self else { return }
            if holds {
                hotKeys.bind(.countdownCancel, to: .escape) { [weak self] in self?.screenRecording.cancelCountdown() }
            } else {
                hotKeys.unbind(.countdownCancel)
            }
        }
        screenRecording.showMeetingsTab = { [weak self] in
            guard let self else { return }
            if self.settings.isEnabled(.meetings) { self.appState.select(.meetings) }
            self.statusItem?.show()
        }
        screenRecording.notify = { [weak self] title, body in
            // Nothing of ours speaks over a call: what a recording made during a meeting has to say
            // is written beside it, in the meeting.
            guard let self, self.notifier.policy.postsRecordingEnd else { return }
            // Never asks for permission from here: a prompt over a call or a shared screen is worse
            // than no banner, and the same words are in the Meetings tab and on the row of the list.
            Task {
                await self.notifier.postIfAlreadyAllowed(
                    identifier: "taskbar.screen-recording.\(UUID().uuidString)", title: title, body: body
                )
            }
        }
        screenRecordingLifecycle.start(model: screenRecording)
        meetingLifecycle.alsoBeforeQuitting = { [weak self] in await self?.screenRecordingLifecycle.finishBeforeQuitting() }
        screenRecording.recoverAtLaunch()
    }

    /// Whether the app may quit now: a meeting being recorded asks first, and a screen recording
    /// that is running is finished first, without asking.
    func shouldTerminate() -> NSApplication.TerminateReply {
        let reply = meetingLifecycle.shouldTerminate()
        if reply == .terminateNow, screenRecordingLifecycle.needsToFinishBeforeQuitting {
            // No meeting to ask about. The file is finished for a bounded time; what is not, is
            // finished at the next launch.
            Task {
                await screenRecordingLifecycle.finishBeforeQuitting()
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        guard reply != .terminateCancel, !notifier.policy.remindersAreLoud else { return reply }

        // While a meeting is live the next day's reminders were scheduled to arrive silently (see
        // `meetingStateChanged`), and nothing else puts them back when the app goes away mid-meeting:
        // they would stay silent until the next launch. So they are scheduled loud again on the way
        // out. Best effort: the notification centre has to hear of them before the process ends. A
        // crash is covered by the next launch, which schedules them from the calendar again.
        notifier.policy = NotificationPolicy(meetingIsLive: false)
        let restore = agenda.rescheduleReminders()
        let restoreTasks = taskReminders.policyChanged()
        guard reply == .terminateNow else { return reply }
        Task {
            _ = await TimeLimit.run(within: .seconds(1.5)) {
                await restore.value
                await restoreTasks.value
            }
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func shutdown() {
        // A live meeting is stopped here, synchronously: the journal is closed and the meeting is
        // marked, so the next launch can offer to summarise it.
        meetings.stopImmediately()
        // A summary still being written would otherwise outlive the app; the meeting keeps its
        // transcript and the history offers "Summarize now".
        OwnedProcesses.terminateAll()
        speechRefinement.shutdown()
        assistant.stopDictation()
        agents.stop()
        clipboardMonitor.stop()
        flushStores()
    }

    /// Saves whatever the debounced stores are still holding.
    private func flushStores() {
        tasks.flush()
        notes.flush()
        links.flush()
        clipboard.flush()
    }

    // MARK: Observation

    /// Applies `apply` now, and again after each change to the values `reads` touches.
    /// `withObservationTracking` reports only the first change, so the tracking is re-armed each time.
    private func observe(
        reads: @escaping @MainActor @Sendable () -> Void,
        apply: @escaping @MainActor @Sendable () -> Void
    ) {
        apply()
        rearm(reads: reads, apply: apply)
    }

    private func rearm(
        reads: @escaping @MainActor @Sendable () -> Void,
        apply: @escaping @MainActor @Sendable () -> Void
    ) {
        withObservationTracking(reads) { [weak self] in
            Task { @MainActor in
                apply()
                self?.rearm(reads: reads, apply: apply)
            }
        }
    }

    // MARK: Clipboard history

    /// Runs the pasteboard monitor only while clipboard history is enabled.
    private func updateClipboardMonitoring() {
        if settings.keepsClipboardHistory {
            clipboardMonitor.start()
        } else {
            clipboardMonitor.stop()
        }
    }

    private func observeClipboardSetting() {
        observe(
            reads: { [settings] in _ = settings.keepsClipboardHistory },
            apply: { [weak self] in self?.updateClipboardMonitoring() }
        )
    }

    /// Reconciles the task reminders when "Remind me of due tasks" or its time of day changes.
    private func observeTaskReminderSettings() {
        observe(
            reads: { [settings] in
                _ = settings.remindsOfDueTasks
                _ = settings.dueTaskReminderMinute
                // Reminders belong to the Tasks tab: turning it off removes them, turning it on brings them back.
                _ = settings.isEnabled(.tasks)
            },
            apply: { [weak self] in self?.taskReminders.settingsChanged() }
        )
    }

    private func panelVisibilityChanged(_ isVisible: Bool) {
        Log.app.debug("popover \(isVisible ? "shown" : "hidden", privacy: .public)")
        updateBackgroundActivity()
        guard !isVisible else { return }
        // Closing is the natural moment to make sure nothing is left unsaved or recording.
        assistant.stopDictation()
        flushStores()
    }

    // MARK: Background activity

    /// Runs only the sampling the visible screen needs and, with the popover closed, none at
    /// all. This is decided here rather than in SwiftUI modifiers because a hidden window
    /// stops updating its views, and the work must stop exactly then.
    private func updateBackgroundActivity() {
        let isVisible = appState.isPanelVisible
        let tab = settings.visibleTab(for: appState.selectedTab)
        let showsTab = isVisible && !appState.isShowingSettings && !appState.isSearching
        let showsMeetingsTab = showsTab && tab == .meetings
        // Ask collects its own snapshot when a question is sent, so only Overview needs sampling.
        let showsSystemOverview = showsTab && tab == .system
            && settings.visibleSystemSection(for: appState.systemSection) == .overview

        system.showsStoppedContainers = settings.showsStoppedContainers
        system.setPanelVisible(isVisible)
        system.setDetailVisible(showsSystemOverview)
        ports.setVisible(showsSystemOverview)
        peripherals.setVisible(showsSystemOverview)
        agents.setVisible(showsTab && tab == .agents)
        git.setVisible(showsTab && tab == .git)
        usage.setVisible(showsTab && tab == .agents && usage.section == .usage)
        agenda.setVisible(isVisible && settings.isEnabled(.calendar))

        // The one deliberate exception to "no work while the popover is closed": a meeting that is
        // being recorded keeps recording with every window closed. What it costs while nothing
        // shows it is the audio and the recogniser; the live transcript and the meters are only
        // built while the panel or the Meetings tab is on screen.
        meetings.setLiveViewsVisible(meetingPanel?.isPanelVisible == true || showsMeetingsTab)
        if showsMeetingsTab {
            meetings.refreshHistory()
            if meetingSummaryUnseen {
                meetingSummaryUnseen = false
                refreshStatusItem()
            }
        }
    }

    private func observeActivityInputs() {
        observe(
            reads: { [appState, usage, settings, meetings] in
                _ = appState.isPanelVisible
                _ = appState.selectedTab
                _ = appState.systemSection
                _ = appState.isShowingSettings
                _ = appState.isSearching
                _ = usage.section
                _ = settings.disabledTabs
                _ = settings.showsStoppedContainers
                _ = meetings.phase
            },
            apply: { [weak self] in self?.updateBackgroundActivity() }
        )
    }

    /// Remembers the System segment, so the popover opens where it was left after a relaunch.
    private func observeSystemSection() {
        observe(
            reads: { [appState] in _ = appState.systemSection },
            apply: { [appState, settings] in settings.lastSystemSection = appState.systemSection }
        )
    }

    // MARK: Actions exposed to views

    private var actions: AppActions {
        AppActions(
            quit: { NSApp.terminate(nil) },
            openTaskBoard: { [weak self] in self?.openTaskBoard() },
            revealDataFolder: { [paths] in Opener.revealInFinder(paths.supportDirectory) },
            requestNotificationPermission: { [weak self] in
                guard let self else { return }
                Task { await self.appState.holdingOpen { await self.notifier.requestAuthorization() } }
            }
        )
    }

    private func notifyAttention(for session: AgentSession) {
        guard settings.notifiesOnAttention, notifier.policy.postsAgentAttention else { return }
        // No banner when the user is already looking at the agents list.
        if appState.isPanelVisible, appState.selectedTab == .agents { return }
        notifier.post(
            identifier: "taskbar.agent.\(session.id)",
            title: "\(session.projectName) is waiting for you",
            body: session.statusDetail ?? session.status.label
        )
    }

    // MARK: Global shortcuts

    /// Registers the shortcuts, and re-registers them whenever the user records new ones.
    private func observeShortcutSettings() {
        observe(
            reads: { [settings, meetings, screenRecording] in
                _ = settings.toggleShortcut
                _ = settings.voiceShortcut
                _ = settings.screenRecordingShortcut
                _ = settings.screenRecordingPauseShortcut
                for shortcut in MeetingShortcut.allCases { _ = settings.shortcut(for: shortcut) }
                // The meeting-only keys are captured while a meeting records, and released at Stop.
                _ = meetings.phase.registersActionHotKeys
                // So is the screen recording's pause key, while a recording is under way.
                _ = screenRecording.phase.registersPauseHotKey
            },
            apply: { [weak self] in self?.bindShortcuts() }
        )
    }

    private func bindShortcuts() {
        hotKeys.bind(.togglePanel, to: settings.toggleShortcut) { [weak self] in
            self?.statusItem?.toggle()
        }
        hotKeys.bind(.voiceCapture, to: settings.voiceShortcut) { [weak self] in
            self?.startVoiceNote()
        }
        // Always registered, so a recording can be stopped from any app. Absent below macOS 15.
        if screenRecording.isAvailable {
            let isAvailable = hotKeys.bind(.screenRecording, to: settings.screenRecordingShortcut) { [weak self] in
                self?.screenRecording.toggle()
            }
            // Remembered so Settings can say "In use" next to a combo the system refused.
            screenRecording.shortcutIsUnavailable = !isAvailable
            // No key until the person records one, and then only while a recording is under way: it does
            // nothing otherwise, and a key that does nothing is better left to the app in front.
            let pauseCombo = screenRecording.phase.registersPauseHotKey ? settings.screenRecordingPauseShortcut : nil
            let pauseIsAvailable = hotKeys.bind(.screenRecordingPause, to: pauseCombo) { [weak self] in
                self?.screenRecording.togglePause()
            }
            screenRecording.pauseShortcutIsUnavailable = !pauseIsAvailable
        }
        bindMeetingShortcuts()
    }

    private func bindMeetingShortcuts() {
        let live = meetings.phase.registersActionHotKeys
        func bind(_ shortcut: MeetingShortcut, _ handler: @escaping @MainActor () -> Void) {
            let combo = (!shortcut.isMeetingOnly || live) ? settings.shortcut(for: shortcut) : nil
            let isAvailable = hotKeys.bind(shortcut.slot, to: combo) { handler() }
            // Remembered so Settings can say "In use" next to a combo the system refused.
            self.meetings.setShortcutAvailability(shortcut, isAvailable: isAvailable)
        }
        bind(.panel) { [weak self] in self?.meetings.togglePanel() }
        bind(.answer) { [weak self] in self?.meetings.run(.answerLastQuestion) }
        bind(.say) { [weak self] in self?.meetings.run(.whatToSayNow) }
        bind(.screen) { [weak self] in self?.meetings.run(.screenshot(question: nil)) }
        bind(.recap) { [weak self] in self?.meetings.run(.catchUp) }
        bind(.ask) { [weak self] in self?.meetings.focusAsk() }
        bind(.copyAnswer) { [weak self] in self?.meetings.copyCurrentAnswer() }
        bind(.previousAnswer) { [weak self] in self?.meetings.selectPreviousCard() }
        bind(.nextAnswer) { [weak self] in self?.meetings.selectNextCard() }
        bind(.microphone) { [weak self] in self?.meetings.toggleMicrophoneMute() }
        bind(.record) { [weak self] in
            guard let meetings = self?.meetings else { return }
            if meetings.phase.isLive { meetings.stopRecording() } else { meetings.startRecording() }
        }
        bind(.pause) { [weak self] in self?.meetings.togglePause() }
        bind(.movePanel) { [weak self] in self?.meetingPanel?.moveToOtherDisplay() }
    }

    // MARK: Meeting state

    /// Keeps the menu bar icon, its timer and its "new summary" dot in step with the meeting.
    private func observeMeetingState() {
        observe(
            reads: { [meetings, settings] in
                _ = meetings.phase
                _ = meetings.hasUnseenAnswer
                _ = meetings.summariesReadyCount
                _ = meetings.recoveredMeetingIDs
                _ = settings.showsMeetingTimerInMenuBar
            },
            apply: { [weak self] in self?.meetingStateChanged() }
        )
    }

    private func meetingStateChanged() {
        let phase = meetings.phase
        // A summary written in the background for a meeting that was stopped is what the green dot
        // announces; the meeting itself is already on screen in the Done card.
        if meetings.summariesReadyCount != knownSummariesReady {
            knownSummariesReady = meetings.summariesReadyCount
            meetingSummaryUnseen = true
        }
        // The same dot says a meeting was found interrupted when the app started.
        if meetings.recoveredMeetingIDs.count != knownRecoveredMeetings {
            knownRecoveredMeetings = meetings.recoveredMeetingIDs.count
            meetingSummaryUnseen = true
        }
        if phase == .recording, previousMeetingPhase == .preparing { meetings.recordingDidStart() }
        previousMeetingPhase = phase
        // While a meeting is live nothing of ours posts a banner or plays a sound over the call, and
        // reminders already scheduled are scheduled again to arrive silently, then loud again after.
        let policy = NotificationPolicy(meetingIsLive: phase.isLive)
        if policy != notifier.policy {
            notifier.policy = policy
            agenda.rescheduleReminders()
            taskReminders.policyChanged()
        }
        // Seeing the tab is what clears the dot; a meeting that finishes while the tab is open
        // is seen at once.
        updateBackgroundActivity()

        statusTimerTask?.cancel()
        statusTimerTask = nil
        if settings.showsMeetingTimerInMenuBar, phase.isLive {
            statusTimerTask = Task { [weak self] in
                while !Task.isCancelled {
                    self?.refreshStatusItem()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
        refreshStatusItem()
    }

    /// Composes what the icon signals from the meeting and the agents.
    private func refreshStatusItem() {
        let showsTimer = settings.showsMeetingTimerInMenuBar && meetings.phase.isLive
        statusItem?.update(StatusItemState(
            phase: meetings.phase,
            timerText: showsTimer ? meetings.timerText() : nil,
            badge: agentBadge,
            hasUnseenMeeting: meetingSummaryUnseen,
            hasUnseenAnswer: meetings.hasUnseenAnswer,
            showsScreenRecordingMark: screenRecording.phase.needsMarkOnMainIcon(stopIconIsVisible: screenStopItemIsOnScreen)
        ))
    }

    /// Opens a fresh note and starts dictating into it right away.
    private func startVoiceNote() {
        // Both this and a meeting use the microphone, so the meeting wins and says so.
        if meetings.phase.isLive || meetings.phase == .preparing {
            meetings.showToast("Dictation is off while a meeting uses the microphone")
            return
        }
        statusItem?.show()
        appState.select(.notes)
        let noteID = notes.createNote(kind: .note)
        let notes = notes
        Task { [assistant] in
            // Let the editor appear before the transcript starts flowing into it.
            try? await Task.sleep(for: .milliseconds(250))
            assistant.toggleDictation(
                targetID: "note-\(noteID.uuidString)",
                text: "",
                insertionOffset: nil,
                read: { notes.note(withID: noteID)?.body ?? "" }
            ) { notes.setBody(noteID, to: $0) }
        }
    }

    // MARK: Keyboard handling inside the popover

    /// Escape steps back one level at a time and finally closes the popover.
    private func handleEscape() -> Bool {
        if assistant.dictationState != .idle {
            assistant.stopDictation()
        } else if assistant.proposal != nil {
            assistant.discardProposal()
        } else if appState.isSearching {
            appState.endSearch()
        } else if appState.isShowingSettings {
            appState.isShowingSettings = false
        } else if !stepBackInCurrentTab() {
            statusItem?.hide()
        }
        return true
    }

    private func stepBackInCurrentTab() -> Bool {
        switch settings.visibleTab(for: appState.selectedTab) {
        case .tasks:
            return tasks.goBack()
        case .notes:
            return notes.closeEditor()
        case .agents:
            guard agents.selectedSessionID != nil else { return false }
            agents.select(nil)
            return true
        case .links:
            return links.stepBack()
        case .git:
            return git.closeDetail()
        case .system:
            // Ask has nothing of its own to close, so Escape goes straight back to Overview.
            guard settings.visibleSystemSection(for: appState.systemSection) == .ask else { return false }
            appState.systemSection = .overview
            return true
        case .meetings:
            // The recordings list, presets, a meeting's detail and the live screen each go back to the list first.
            return screenRecording.stepBack() || meetings.stepBack()
        case .clipboard, .calendar:
            return false
        }
    }

    private func handleCommandKey(_ key: String) -> Bool {
        switch key {
        case "f":
            appState.beginSearch()
        case "n":
            createNewItem()
        case "b":
            openTaskBoard()
        case "p":
            appState.isPinned.toggle()
        case ",":
            appState.isSearching = false
            appState.isShowingSettings.toggle()
        case "w":
            statusItem?.hide()
        case "d":
            // Dictate in the text field that has the keyboard; anything else leaves the key alone.
            return assistant.toggleDictationInFocusedField()
        default:
            // ⌘1…⌘9 jump to the nth visible tab.
            guard let number = Int(key), number >= 1, number <= settings.enabledTabs.count else { return false }
            let tab = settings.enabledTabs[number - 1]
            appState.select(tab)
            settings.lastTab = tab
        }
        return true
    }

    private func createNewItem() {
        if appState.selectedTab == .notes, !appState.isShowingSettings, !appState.isSearching {
            notes.createNote()
        } else if appState.selectedTab == .links, !appState.isShowingSettings, !appState.isSearching {
            // Inside a folder, ⌘N focuses the paste box; on the home grid it makes a new folder.
            if links.openFolderID == nil { links.createFolder() }
        } else if appState.selectedTab == .meetings, !appState.isShowingSettings, !appState.isSearching {
            // On Meetings, ⌘N is the title of the next meeting: back to the list, where its card is.
            meetings.showHome(focusingTitle: true)
        } else {
            appState.select(.tasks)
        }
        appState.requestPrimaryFocus()
    }

    // MARK: URL scheme

    /// Carries out a `taskbar://` command from Shortcuts, Raycast, a script, and so on.
    func handle(_ command: URLCommand) {
        Log.app.info("URL command: \(command.name, privacy: .public)")
        // A link cannot raise a full-screen overlay over a call that is being prepared or recorded.
        guard !command.isIgnored(whileMeeting: meetings.phase) else {
            Log.app.info("URL command ignored while a meeting is under way")
            return
        }
        switch command {
        case .open:
            statusItem?.show()
        case .toggle:
            statusItem?.toggle()
        case .close:
            statusItem?.hide()
        case .showTab(let name):
            // `ask` was a tab of its own before it moved into System, and scripts may still use it.
            if name == SystemSection.ask.rawValue {
                guard settings.isEnabled(.system), settings.isShown(.ask) else { return }
                appState.showSystem(.ask)
            } else {
                guard let tab = AppTab(rawValue: name), settings.isEnabled(tab) else { return }
                if tab == .system {
                    appState.showSystem()
                } else {
                    appState.select(tab)
                }
            }
            statusItem?.show()
        case .showMeetingPanel:
            // The Ready card only. A URL can be opened by any app or web page, so it never starts
            // capture, whatever "Start recording when the panel opens" says.
            meetings.openPanel(startingIfConfigured: false)
        case .recordScreen:
            // The picker only: what to record is chosen on screen, so a link cannot start anything.
            screenRecording.showPicker()
        case .showTask(let id):
            // What clicking a reminder does. A task that was deleted since is only said so: a link
            // with an id nobody has (any app can open one) does not move the person in the Tasks tab.
            if settings.isEnabled(.tasks) { appState.select(.tasks) }
            if TaskTree.find(id, in: tasks.tasks) != nil {
                tasks.open(id)
            } else {
                appState.showToast("That task no longer exists")
            }
            statusItem?.show()
        case .addTask(let title):
            // Capturing is silent: the popover is not forced open over the user's work.
            tasks.add(title: title, under: nil)
            tasks.flush()
        case .addNote(let text, let isPrompt):
            notes.insert(Note(body: text, kind: isPrompt ? .prompt : .note))
            notes.flush()
        }
    }

    // MARK: Menu

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu()
        if meetings.isAvailable { addMeetingItems(to: menu) }
        if screenRecording.isAvailable { addScreenRecordingItem(to: menu) }
        menu.addItem(ClosureMenuItem(title: "Open TaskBar") { [weak self] in
            self?.statusItem?.show()
        })
        menu.addItem(ClosureMenuItem(title: "Task Board") { [weak self] in
            self?.openTaskBoard()
        })
        menu.addItem(ClosureMenuItem(title: "Settings…") { [weak self] in
            guard let self else { return }
            self.appState.isShowingSettings = true
            self.statusItem?.show()
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "Quit TaskBar") { NSApp.terminate(nil) })
        return menu
    }

    /// "Record Screen…", or "Stop Screen Recording, 2:14" while one runs. The time is worked out
    /// now, as the menu opens: nothing ticks for it.
    private func addScreenRecordingItem(to menu: NSMenu) {
        let item = ScreenRecordingLabels.menuItem(for: screenRecording.phase, elapsed: screenRecording.elapsed())
        if item.isEnabled {
            menu.addItem(ClosureMenuItem(title: item.title) { [weak self] in self?.screenRecording.toggle() })
        } else {
            // Without an action, so the menu draws it greyed.
            menu.addItem(NSMenuItem(title: item.title, action: nil, keyEquivalent: ""))
        }
        if let pause = ScreenRecordingLabels.pauseMenuItem(for: screenRecording.phase) {
            menu.addItem(ClosureMenuItem(title: pause) { [weak self] in self?.screenRecording.togglePause() })
        }
        // The list and the last result live in the Meetings tab. With the tab off the menu is the only
        // way to the files, so it opens the folder instead.
        menu.addItem(ClosureMenuItem(title: ScreenRecordingLabels.recordingsMenuItem) { [weak self] in
            self?.showScreenRecordings()
        })
        menu.addItem(.separator())
    }

    /// "Screen Recordings": the list in the popover when the Meetings tab is on, the recordings folder
    /// in Finder when it is off.
    private func showScreenRecordings() {
        guard settings.isEnabled(.meetings) else {
            Opener.revealInFinder(screenRecording.recordingsFolder)
            return
        }
        appState.select(.meetings)
        screenRecording.showList()
        statusItem?.show()
    }

    /// The meeting entries at the top of the right-click menu: how to start one when idle, and what
    /// to do with the one in progress otherwise.
    private func addMeetingItems(to menu: NSMenu) {
        let panelIsVisible = meetingPanel?.isPanelVisible == true
        switch meetings.phase {
        case .recording, .paused:
            let header = NSMenuItem(title: "Recording, \(meetings.timerText())", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(ClosureMenuItem(title: panelIsVisible ? MeetingLabels.hidePanel : MeetingLabels.showPanel) { [weak self] in
                self?.meetings.togglePanel()
            })
            if let name = meetingPanel?.nextDisplayName {
                menu.addItem(ClosureMenuItem(title: "Move Panel to \(name)") { [weak self] in
                    self?.meetingPanel?.moveToOtherDisplay()
                })
            }
            // The link keeps working with the panel hidden, and this menu is where the person looks.
            if meetingRemote.isOn {
                menu.addItem(ClosureMenuItem(title: "Stop Showing Answers on Another Device") { [weak self] in
                    self?.meetingRemote.turnOff()
                })
            }
            menu.addItem(ClosureMenuItem(title: meetings.phase == .paused ? "Resume" : "Pause") { [weak self] in
                self?.meetings.togglePause()
            })
            menu.addItem(ClosureMenuItem(title: MeetingLabels.stopMenuBarItem(summarizes: settings.summarizesOnStop)) { [weak self] in
                self?.meetings.stopRecording()
            })
        case .idle, .done:
            menu.addItem(ClosureMenuItem(title: "Start Recording") { [weak self] in
                self?.meetings.openPanel(startingIfConfigured: false)
                self?.meetings.startRecording()
            })
            // Showing the panel from here only shows its Ready card: it never starts a recording.
            menu.addItem(ClosureMenuItem(title: panelIsVisible ? MeetingLabels.hidePanel : MeetingLabels.showPanel) { [weak self] in
                guard let meetings = self?.meetings else { return }
                if panelIsVisible { meetings.hidePanel() } else { meetings.openPanel(startingIfConfigured: false) }
            })
        case .preparing:
            break
        }
        menu.addItem(.separator())
    }
}

/// A menu item that runs a closure.
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func run() {
        handler()
    }
}
