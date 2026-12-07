import AppKit
import Observation
import TaskBarCore

/// Captures the screen for the assistant and returns it as JPEG. Throws what the answer card
/// should say when it cannot (`ScreenCaptureFailure`). While no provider is set, the Screen action
/// says so on its card.
typealias ScreenshotProvider = @MainActor () async throws -> Data

/// What the user has filled in for the next meeting, on the Ready card or the Meetings tab.
struct MeetingDraft: Equatable {
    var title = ""
    var presetID: UUID?
    var language: MeetingLanguage = .englishUS
    var otherParty = ""
    var extraContext = ""
    /// How answers should look in this meeting, added to the preset's own answer style.
    var answerStyle = ""
    var files: [URL] = []
    var calendarEvent: MeetingCalendarEvent?
    /// The model that answers during this meeting. Nil follows the live default in Settings until
    /// one is picked here or by a preset, so a draft left open does not keep a default the user has
    /// since changed.
    var model: MeetingModelChoice?
    /// The model for the summary. Nil follows Settings. There is no picker for it: only continuing a
    /// meeting sets it, to the one the earlier meeting used.
    var summaryModel: MeetingModelChoice?
    /// The earlier meeting this one carries on from, shown as a chip on the setup.
    var continuesFrom: MeetingReference?
    /// "Also record the screen": Start opens the picker first, and choosing starts both.
    var recordsScreen = false
}

/// Where a recording's audio and permission come from. The app uses the microphone and the Mac's
/// audio output; a developer command swaps in files, so the whole of start, stop and what follows can
/// be run without a microphone or a system prompt.
struct MeetingCapture {
    var requestMicrophone: @MainActor () async -> Bool
    var makeSources: @MainActor () -> (me: (any AudioSource)?, them: (any AudioSource)?)

    static let live = MeetingCapture(
        requestMicrophone: { await DictationPermissions.requestMicrophone() },
        makeSources: {
            let them: (any AudioSource)? = if #available(macOS 14.2, *) { SystemAudioSource() } else { nil }
            return (MicrophoneSource(), them)
        }
    )
}

/// A meeting on disk, as the history lists it.
struct MeetingEntry: Identifiable, Equatable, Sendable {
    var folder: MeetingFolder
    var meeting: Meeting

    var id: String { folder.name }
}

/// Why a recording could not start, in words for the banner.
struct MeetingStartProblem: Equatable {
    var message: String
    /// The fix is in System Settings > Privacy & Security.
    var offersPrivacySettings: Bool
}

/// The two audio levels the meters draw. A separate small object, so a reading ten times a second
/// redraws the meters and nothing else.
@MainActor
@Observable
final class MeetingAudioLevels {
    private(set) var me: Float = 0
    private(set) var them: Float = 0

    func update(me: Float, them: Float) {
        // Differences the eye cannot see are not worth a redraw.
        if abs(me - self.me) > 0.02 || (me == 0) != (self.me == 0) { self.me = me }
        if abs(them - self.them) > 0.02 || (them == 0) != (self.them == 0) { self.them = them }
    }

    func reset() {
        me = 0
        them = 0
    }
}

/// Everything the meeting interface reads and does: the Meetings tab, the floating panel, the
/// recording strip and the menu bar all bind to this.
///
/// It owns the phase of the live meeting (through `MeetingPhase`'s reducer), the `MeetingSession`
/// that runs it, the draft of the next one, the history and the presets. Recorder snapshots are
/// only subscribed to while a view that shows them is on screen; the recording itself runs
/// regardless, which is the one deliberate exception to "no work while the popover is closed".
///
/// Meetings need macOS 26. Below it `isAvailable` is false and every intent does nothing.
@MainActor
@Observable
final class MeetingsViewModel {
    // MARK: State: the live meeting

    let isAvailable: Bool
    private(set) var phase = MeetingPhase.idle
    /// Stop was pressed and the recorder is finishing what it was recognising.
    private(set) var isStopping = false
    /// The meeting is saved but its last files (index, backup of the session) are still written.
    private(set) var isFinalizing = false
    private(set) var startProblem: MeetingStartProblem?

    private(set) var liveTitle = ""
    private(set) var language = MeetingLanguage.englishUS
    private(set) var speakerNames = SpeakerNames()
    private(set) var isMicrophoneMuted = false
    /// Whether the other side is being heard. Only a minute of Mac audio that was delivered and was
    /// silent, after the microphone has spoken, is reported as a problem (a permission macOS
    /// blocked without saying so); before that, and on a Mac where nothing plays and so nothing is
    /// delivered, the panel just says it is waiting.
    private(set) var otherSide = OtherSideStatus.waiting
    /// Why a side is missing from the recording, when one is: a microphone that gave up, speech
    /// recognition that could not start. Nil while both sides work.
    private(set) var sourceNotice: String?
    /// What is wrong with each side, kept apart from the text so the notice can offer to start the
    /// right one again.
    private(set) var sourceProblems = SourceProblems()
    /// Sides whose "Restart microphone" or "Try again" was pressed and has not finished. Starting
    /// takes one to ten seconds, and the notice shows until it does.
    var restartingSources: Set<MeetingSpeaker> = []
    /// Echo-filtered and assembled, from the recorder's snapshots.
    private(set) var turns: [SpeakerTurn] = []
    /// Words still being recognised, per speaker.
    private(set) var volatile: [MeetingSpeaker: String] = [:]
    /// Nil when no meeting is live or finished.
    private(set) var timer: RecordingTimer?
    let levels = MeetingAudioLevels()
    /// The Ready card's preflight, the sound check and the one-time speakers hint (see
    /// `MeetingsViewModel+Preflight.swift`).
    let preflight = MeetingPreflightModel()
    /// The lines the panel says once (see `MeetingHintsModel`).
    let hints = MeetingHintsModel()
    /// A short confirmation shown at the bottom of the panel.
    private(set) var toast: String?
    /// What the Shortcuts section shows as "In use": the combos the system refused.
    private(set) var unavailableShortcuts: Set<MeetingShortcut> = []
    /// An answer (or a failure) arrived while the panel was not on screen. The menu bar icon shows
    /// a dot for it until the panel is shown, since nothing else tells the person it is there.
    private(set) var hasUnseenAnswer = false
    /// An answer the assistant gave by itself arrived while an earlier one was being read with `‹ ›`.
    /// The panel stays where it is and the pager says there is a newer one, until it is reached.
    private(set) var newerAnswerWaiting = false
    /// How long the Mac slept, when it slept for so long that the recording was left paused instead of
    /// resuming (see `SleepWakePolicy`). The panel says so, with Resume and Stop, until the person
    /// does one of them.
    private(set) var longSleepDuration: TimeInterval?
    /// The Mac slept and that ended a screen recording while this meeting was live. Notifications are
    /// silenced during a meeting, so the panel says it until the person dismisses it.
    private(set) var screenRecordingStoppedForSleep = false

    // MARK: State: setup, history, presets

    var draft = MeetingDraft()
    private(set) var presets: [MeetingPreset]
    private(set) var history: [MeetingEntry] = []
    private(set) var selectedMeetingID: String?
    /// What the Meetings tab remembers besides the live meeting (see `MeetingsViewModel+Library`).
    let library = MeetingLibraryState()
    /// Text of a summary being written for a meeting in the history, by entry id.
    private(set) var streamingSummaries: [String: String] = [:]
    /// When each summary being written was started, by entry id, for the seconds it shows.
    private(set) var summaryStartedAt: [String: Date] = [:]
    /// Why a summary could not be written, by entry id, until the next attempt.
    private(set) var summaryFailures: [String: String] = [:]
    /// Counts the summaries that finished for a meeting just stopped, so the menu bar icon can say
    /// one is ready.
    private(set) var summariesReadyCount = 0
    /// Entries a request is running for (summary, question).
    private(set) var busyEntries: Set<String> = []
    /// Captures the screen for the Screen action; set by the app environment. While nil, Screen
    /// shows a card saying it is not available.
    var screenshotProvider: ScreenshotProvider?

    // MARK: Collaborators

    /// The calendar event that is on at a given moment, which names a meeting started without a title.
    /// Set by the app environment, which owns the calendar.
    @ObservationIgnored var calendarEventInProgress: (@MainActor (Date) -> MeetingCalendarEvent?)?
    /// Where a second pass over finished speech comes from, when the person turned it on and it can
    /// run. Set by the app environment; nil leaves meetings with Apple's text alone.
    @ObservationIgnored var speechRefinement: SpeechRefinementModel?
    /// The audio and the permission a recording starts with. Only a developer command changes it.
    @ObservationIgnored var capture = MeetingCapture.live
    /// Called to show or hide the floating panel. Set by the app environment.
    @ObservationIgnored var panelPresenter: MeetingPanelPresenting?
    /// Called to open the popover on the Meetings tab.
    @ObservationIgnored var showPopover: (() -> Void)?
    /// Called with the new folder when the setting for where meetings are saved changes.
    @ObservationIgnored var meetingsFolderDidChange: ((URL) -> Void)?
    /// Called, and awaited, before a recording ends, so that a screen recording that belongs to the
    /// meeting is finished and recorded in it before the meeting is saved for the last time. Set by
    /// the app environment.
    @ObservationIgnored var beforeRecordingEnds: (@MainActor (MeetingSession) async -> Void)?
    /// Whether a screen recording is running, which pausing the meeting does not pause. Set through
    /// `ScreenRecordingViewModel.connect(to:)`, so the two captures stay apart. Read while a view
    /// draws, so a change in the recorder redraws it.
    @ObservationIgnored var screenRecordingIsRunning: @MainActor () -> Bool = { false }

    @ObservationIgnored let settings: SettingsStore
    @ObservationIgnored let paths: AppPaths
    @ObservationIgnored let appState: AppState
    @ObservationIgnored private let presetStore: JSONFileStore<MeetingPresetsDocument>
    /// Observed, because views read the session's cards and status through this model.
    private(set) var session: MeetingSession?
    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    @ObservationIgnored private var liveViewsAreVisible = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    /// The scan of the meetings folder that is running, if one is.
    @ObservationIgnored private var historyTask: Task<Void, Never>?
    /// Someone asked for the history while a scan was running, so one more is due when it ends.
    @ObservationIgnored private var historyIsStale = false
    @ObservationIgnored private var previewElapsed: TimeInterval?
    @ObservationIgnored private var previewCards: [AnswerCard] = []
    @ObservationIgnored private var previewMeeting: MeetingEntry?
    @ObservationIgnored private var previewAnswersAutomatically = false
    @ObservationIgnored fileprivate(set) var isPreview = false
    @ObservationIgnored private var selectedCardID: UUID?
    /// Pauses and resumes asked of the recorder that it has not answered yet.
    @ObservationIgnored private var pauseRequestsInFlight = 0
    /// The removal of a recording that was not worth keeping. A new recording waits for it.
    @ObservationIgnored private var discardTask: Task<Void, Never>?
    /// The summaries being written, by entry id, so one can be skipped.
    @ObservationIgnored private var summaryTasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var skippedSummaries: Set<String> = []
    /// The system's microphone prompt is up, or about to be: the first step of getting ready.
    private(set) var isAskingForMicrophone = false
    /// The language the recogniser's own confidence says the call may be in instead, offered once
    /// per language in a meeting (see `LanguageSuspicion`).
    private(set) var languageSuggestion: MeetingLanguage?
    @ObservationIgnored private var languagesSuggested: Set<MeetingLanguage> = []
    /// A change of language is waiting for the recorder.
    private(set) var isSwitchingLanguage = false
    /// Folder names of the meetings the last run left recording, found when the app started.
    var recoveredMeetingIDs: [String] = []
    /// The screen is being captured for a Screen request.
    @ObservationIgnored private var isCapturingScreenshot = false
    /// Which attempt to start a recording is the current one. A cancelled attempt may still be
    /// waiting on a permission or a speech model when another begins, and must not touch it.
    @ObservationIgnored private var preparationToken = 0
    /// How the screen recorder is reached for "Also record the screen". Set when it is joined to the
    /// meetings (`ScreenRecordingViewModel.connect`); nil below macOS 15, where there is none.
    @ObservationIgnored var screenStart: MeetingScreenStartLink?
    /// The picker is open for a start that waits for it.
    var isChoosingScreen = false
    /// Why the last Start did nothing: the screen was not chosen. Shown on the Ready card until the
    /// next try or until the switch changes.
    var screenNotice: String?
    /// What was chosen in the picker, held until the meeting is recording, when the screen recording
    /// begins as one made during a meeting does.
    @ObservationIgnored var pendingScreen: CaptureChoice?

    init(settings: SettingsStore, paths: AppPaths, appState: AppState) {
        self.settings = settings
        self.paths = paths
        self.appState = appState
        if #available(macOS 26.0, *) { isAvailable = true } else { isAvailable = false }
        presetStore = JSONFileStore(url: paths.meetingPresetsFile)
        presets = presetStore.loadOrRecover(default: MeetingPresetsDocument()).document.presets
        resetDraft()
    }

    // MARK: Derived state

    /// The folder meetings are saved in.
    var meetingsRoot: URL { settings.meetingsDirectory(default: paths.meetingsDirectory) }

    var store: MeetingStore { MeetingStore(root: meetingsRoot) }

    /// The requests of the live meeting, oldest first.
    var cards: [AnswerCard] { session?.cards ?? previewCards }

    /// The card the panel shows: the one picked with ‹ ›, else the newest.
    var currentCard: AnswerCard? {
        if let selectedCardID, let card = cards.first(where: { $0.id == selectedCardID }) { return card }
        return cards.last
    }

    /// The position of `currentCard` among the cards, counting from zero.
    var currentCardIndex: Int? {
        guard let card = currentCard else { return nil }
        return cards.firstIndex { $0.id == card.id }
    }

    /// Why quick actions are off, when they are: there is no assistant at all.
    var assistantUnavailableReason: String? {
        guard phase.isLive, let session, !session.hasAssistant else { return nil }
        return session.agentStatus.unavailableMessage
    }

    /// Files the person attached that did not make it into the meeting. Nil when all did.
    var attachmentNotice: String? { phase.isLive ? session?.attachmentNotice : nil }

    /// The assistant's last known problem (not signed in, not responding), shown as a notice.
    var assistantNotice: String? {
        session?.agentStatus.unavailableMessage
    }

    /// A question from the other side is waiting for an answer: the last "Them" turn ends in a
    /// question mark and nothing was asked for since. Draws the small dot on the Answer button.
    var questionIsWaiting: Bool {
        guard phase.isLive,
              let question = turns.last(where: { $0.speaker == .them }),
              QuestionCue.isQuestion(question.text)
        else { return false }
        let lastAnswer = cards.last { $0.action == .answerLastQuestion }
        return (lastAnswer?.askedAt ?? -1) < question.end
    }

    /// The assistant answers the other side's questions by itself in the live meeting.
    var answersAutomatically: Bool { session?.answersAutomatically ?? previewAnswersAutomatically }

    /// The microphone has produced speech: the call is plainly under way. The sound-check offer and
    /// the other-side status both wait for this.
    var microphoneHasSpoken: Bool { turns.contains { $0.speaker == .me } }

    /// The meeting that just ended, as saved on disk, for the Done card. The history's copy is
    /// preferred once it has been read, because it knows about the summary written since, but not
    /// while it is still the one read during the recording: that one has no words and no end, and
    /// the card would say nothing was transcribed.
    var finishedEntry: MeetingEntry? {
        if let previewMeeting { return previewMeeting }
        guard let session, phase == .done else { return nil }
        let own = MeetingEntry(folder: session.folder, meeting: session.meeting)
        guard let saved = history.first(where: { $0.id == own.id }), saved.meeting.state != .recording else { return own }
        return saved
    }

    /// The summary of this meeting is being written.
    func isSummarizing(_ entry: MeetingEntry) -> Bool {
        summaryStartedAt[entry.id] != nil
    }

    var selectedMeeting: MeetingEntry? {
        history.first { $0.id == selectedMeetingID }
    }

    var selectedPreset: MeetingPreset? {
        presets.first { $0.id == draft.presetID }
    }

    /// The model that answers during the next meeting.
    var draftModel: MeetingModelChoice {
        get { draft.model ?? settings.meetingLiveModel }
        set { draft.model = newValue }
    }

    /// The model the live meeting's assistant answers with now. Nil without a meeting.
    var liveModel: MeetingModelChoice? { session?.model }

    /// The recorded time at `date`, as `12:47`. Frozen while paused.
    func timerText(at date: Date = Date()) -> String {
        if let previewElapsed { return TranscriptMarkdown.timecode(previewElapsed) }
        return timer?.text(at: date) ?? "0:00"
    }

    func elapsed(at date: Date = Date()) -> TimeInterval {
        previewElapsed ?? timer?.elapsed(at: date) ?? 0
    }

    // MARK: Showing views

    /// Shows the panel: the Ready card when idle, the live panel while recording. With "Start
    /// recording when the panel opens" on, opening it from idle starts the recording too.
    ///
    /// - Parameter startingIfConfigured: A URL passes false: it can only show the Ready card,
    ///   never start capture, whatever the setting says.
    func openPanel(startingIfConfigured: Bool = true) {
        guard isAvailable else { return }
        // A Done card nobody is looking at is yesterday's: the shortcut leads to the Ready card, and
        // "Start recording when the panel opens" applies again. One on screen is left as it is.
        if phase.isClosedByHidingThePanel, panelPresenter?.isPanelVisible != true { dismissFinished() }
        // Only from idle: showing a Done card that is still up must not start another meeting.
        let wasIdle = phase == .idle
        if phase.canStart { prepareDraft() }
        panelPresenter?.showPanel()
        if wasIdle, startingIfConfigured, settings.startsRecordingWhenPanelOpens { startRecording() }
    }

    /// Hides the panel. A Done card is closed by it (the summary's own job and the menu bar dot are
    /// not touched), so the next time the panel is shown it is the Ready card.
    func hidePanel() {
        if phase.isClosedByHidingThePanel {
            dismissFinished()
        } else {
            panelPresenter?.hidePanel()
        }
    }

    func togglePanel() {
        guard isAvailable else { return }
        if panelPresenter?.isPanelVisible == true { hidePanel() } else { openPanel() }
    }

    /// Makes the panel's ask field take keyboard focus, showing the panel first if it is hidden.
    func focusAsk() {
        guard isAvailable, phase.isLive else { return }
        panelPresenter?.showPanel()
        panelPresenter?.focusPanelForTyping()
    }

    /// Tells the model whether a view that shows the live transcript and meters is on screen.
    /// The recorder only builds snapshots while someone listens, so the recording costs nothing
    /// extra while the panel and the tab are both closed.
    func setLiveViewsVisible(_ visible: Bool) {
        liveViewsAreVisible = visible
        if visible { subscribeToSnapshots() } else { unsubscribeFromSnapshots() }
    }

    // MARK: Intents: recording

    /// Starts the meeting. With "Also record the screen" on, the picker comes first and the meeting
    /// starts when something is chosen (`MeetingScreenStart`).
    ///
    /// - Parameter surface: Where Start was pressed, so that a picker that was closed brings the
    ///   person back to the card they started from.
    func startRecording(from surface: MeetingStartSurface = .other) {
        guard isAvailable, phase.canStart, !isChoosingScreen else { return }
        screenNotice = nil
        switch MeetingScreenStart.plan(
            recordsScreen: draft.recordsScreen,
            screenRecordingIsAvailable: screenStart?.isAvailable() == true,
            screenRecorderIsBusy: screenStart?.isBusy() == true
        ) {
        case .meetingOnly:
            beginRecording()
        case .meetingOnlyBecauseTheScreenIsBusy:
            beginRecording()
            showToast(MeetingScreenStart.startedWithoutTheScreen)
        case .chooseScreenFirst:
            chooseScreen(thenStartFrom: surface)
        }
    }

    /// Starts the meeting, and the screen recording of `screen` once the meeting is being recorded.
    func beginRecording(withScreen screen: CaptureChoice? = nil) {
        guard isAvailable, phase.canStart else { return }
        pendingScreen = screen
        prepareDraft()
        startProblem = nil
        let effects = phase.handle(.startRequested)
        guard effects.contains(.beginPreparation) else {
            pendingScreen = nil
            return
        }
        resetLiveState()
        panelPresenter?.phaseDidChange(phase)
        preparationToken += 1
        let token = preparationToken
        Task { await prepareAndStart(token: token) }
        showPanelIfStillPreparing(token: token)
    }

    /// How long a recording may get ready before the panel is shown to say what it is waiting for.
    private static let preparationGrace: Duration = .seconds(1)

    /// Starting from the Record pill, a shortcut or the menu bar shows nothing by itself, and the
    /// microphone prompt or a speech model downloading can take a minute: the person would be left
    /// looking at nothing. The Ready card already names the step and has Cancel, so it is shown once
    /// getting ready has taken a moment. A start that is quick never shows it.
    private func showPanelIfStillPreparing(token: Int) {
        Task {
            try? await Task.sleep(for: Self.preparationGrace)
            guard token == preparationToken, phase == .preparing, panelPresenter?.isPanelVisible != true else { return }
            panelPresenter?.showPanel()
        }
    }

    /// Gives up on a recording that is still getting ready: waiting on a permission, or on a speech
    /// model that is downloading for the first time, which can take minutes. The meeting that was
    /// not started is removed and the screen goes back to ready.
    func cancelPreparation() {
        guard phase == .preparing else { return }
        preparationToken += 1
        pendingScreen = nil
        session?.cancelStart()
        session = nil
        _ = phase.handle(.preparationFailed)
        panelPresenter?.phaseDidChange(phase)
    }

    /// Goes without the summary being written for `entry`: its turn is stopped, and the meeting
    /// stays as it was saved.
    func skipSummary(_ entry: MeetingEntry) {
        guard summaryTasks[entry.id] != nil else { return }
        skippedSummaries.insert(entry.id)
        summaryTasks[entry.id]?.cancel()
    }

    func togglePause() {
        guard let session, !isStopping else { return }
        let effects = phase.handle(.pauseToggled)
        for effect in effects {
            switch effect {
            case .pauseRecorder:
                timer?.pause(at: Date())
                requestPause(true, of: session)
            case .resumeRecorder:
                longSleepDuration = nil
                timer?.resume(at: Date())
                requestPause(false, of: session)
            default:
                break
            }
        }
    }

    /// The interface has already changed; the recorder takes seconds to follow. When the last
    /// request has been carried out the recorder's own answer decides what is shown, so a request
    /// it could not honour never leaves the screen saying "recording" over a paused recorder.
    private func requestPause(_ paused: Bool, of session: MeetingSession) {
        pauseRequestsInFlight += 1
        Task {
            let recorderIsPaused = await session.setPaused(paused)
            pauseRequestsInFlight -= 1
            if self.session === session { followRecorder(isPaused: recorderIsPaused) }
        }
    }

    private func followRecorder(isPaused: Bool) {
        guard !isStopping, let next = phase.following(recorderIsPaused: isPaused, requestsInFlight: pauseRequestsInFlight) else { return }
        phase = next
        if next == .paused {
            timer?.pause(at: Date())
        } else {
            longSleepDuration = nil
            timer?.resume(at: Date())
        }
        panelPresenter?.phaseDidChange(phase)
    }

    /// Stops or resumes transcribing the person's own side. It does not touch the call: the other
    /// side still hears the microphone, which is why the wording says "transcribing".
    func toggleMicrophoneMute() {
        guard let session, phase.isLive, !isStopping else { return }
        isMicrophoneMuted.toggle()
        let muted = isMicrophoneMuted
        showToast(muted ? "Not transcribing your microphone" : "Transcribing your microphone again")
        Task { await session.setMicrophoneMuted(muted) }
    }

    func stopRecording() {
        guard let session, phase.isLive, !isStopping else { return }
        isStopping = true
        Task {
            let end = await endRecording(of: session)
            isStopping = false
            let effects = phase.handle(.stopRequested(end.verdict, summarize: settings.summarizesOnStop))
            unsubscribeFromSnapshots()
            levels.reset()
            // "Answer ready in the meeting panel" ends with the meeting: stopped from the menu bar
            // without ever showing the panel, the dot would otherwise stay on the icon for hours.
            hasUnseenAnswer = false
            for effect in effects { perform(effect, session: session) }
            panelPresenter?.phaseDidChange(phase)
            if let message = end.verdict.toast { showToast(message) }
        }
    }

    /// Ends the recorder, once a screen recording that belongs to the meeting has been finished.
    /// Stopping a meeting from anywhere (the panel, the menu, quitting) goes through here.
    func endRecording(of session: MeetingSession) async -> MeetingSession.RecordingEnd {
        await beforeRecordingEnds?(session)
        return await session.endRecording()
    }

    /// Switches the language both sides are transcribed in. The switch shows the new language only
    /// once the recorder has it: preparing the other model can take a while, or fail.
    func setLanguage(_ next: MeetingLanguage) {
        guard let session, phase.isLive, !isStopping, next != language, !isSwitchingLanguage else { return }
        isSwitchingLanguage = true
        Task {
            let applied = await session.setLanguage(next)
            isSwitchingLanguage = false
            guard self.session === session else { return }
            if applied {
                language = next
                languageSuggestion = nil
                settings.meetingLanguage = next
                showToast("Listening for \(next.englishName)")
            } else {
                showToast("Could not switch to \(next.englishName)")
            }
        }
    }

    /// "Switch to Portuguese" on the chip that says the call may not be in the language it is
    /// being transcribed in.
    func acceptLanguageSuggestion() {
        guard let suggested = languageSuggestion else { return }
        setLanguage(suggested)
    }

    func dismissLanguageSuggestion() {
        languageSuggestion = nil
    }

    // MARK: Intents: asking

    /// Asks the assistant. `text` is the user's own words for the actions that take them: the
    /// question of `.question`, or what to ask about a screenshot.
    func run(_ action: MeetingAction, text: String? = nil) {
        // Not while Stop is finishing: the answer would be cut off, and what it records would be
        // written after the meeting has been saved as ended.
        guard isAvailable, phase.isLive, !isStopping, let session else { return }
        let typed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved: MeetingAction
        switch action {
        case .question where typed?.isEmpty == false: resolved = .question(typed ?? "")
        case .screenshot where typed?.isEmpty == false: resolved = .screenshot(question: typed)
        default: resolved = action
        }
        if case .question(let question) = resolved, question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }

        if case .screenshot(let question) = resolved {
            runScreenshot(question: question, session: session)
        } else {
            selectedCardID = session.ask(resolved)
            newerAnswerWaiting = false
        }
    }

    /// Sends what was typed in the panel's field, with a screenshot of the screen when asked to.
    func ask(_ question: String, withScreenshot: Bool) {
        if withScreenshot {
            run(.screenshot(question: nil), text: question)
        } else {
            run(.question(question))
        }
    }

    private func runScreenshot(question: String?, session: MeetingSession) {
        let action = MeetingAction.screenshot(question: question)
        // A second press while the screen is being captured would take a second picture of the same
        // moment for the same request.
        guard !isCapturingScreenshot else { return }
        guard let screenshotProvider else {
            selectedCardID = session.addNotice(for: action, message: "Screen capture is not available yet.")
            return
        }
        isCapturingScreenshot = true
        // The request is not a card until the picture is taken: the trigger must not answer meanwhile.
        session.isPreparingRequest = true
        Task {
            defer {
                isCapturingScreenshot = false
                session.isPreparingRequest = false
            }
            do {
                selectedCardID = session.ask(action, screenshot: try await screenshotProvider())
                newerAnswerWaiting = false
            } catch {
                // The card says why, and for a missing permission offers the way to switch it on.
                selectedCardID = session.addNotice(
                    for: action, message: (error as? LocalizedError)?.errorDescription ?? "The screen could not be captured."
                )
            }
        }
    }

    func retry(_ card: AnswerCard) {
        run(card.action)
    }

    /// Answers with another model from now on, with a toast. The assistant restarts on the same
    /// conversation; a request made meanwhile waits for it.
    func switchModel(to choice: MeetingModelChoice) {
        guard isAvailable, phase.isLive, !isStopping, let session, session.hasAssistant, choice != session.model else { return }
        showToast(choice.isClaudeCodeDefault ? "Now answering with Claude Code's default model" : "Now answering with \(choice.shortLabel)")
        Task { await session.switchModel(to: choice) }
    }

    func stopCurrentAnswer() {
        session?.interruptCurrentAnswer()
    }

    // MARK: Intents: automatic answers

    /// Turns "Answer questions automatically" on or off for the live meeting, from the panel's menu.
    /// Only this meeting: the setting in Settings is what the next one starts with.
    func toggleAnswersAutomatically() {
        guard isAvailable, phase.isLive, !isStopping, let session, session.hasAssistant else { return }
        let on = !session.answersAutomatically
        session.setAnswersAutomatically(on)
        showToast(on ? "Answering questions automatically" : "Not answering automatically")
    }

    /// The person started or stopped typing in the Ask field. While they type, the assistant does
    /// not answer by itself: they are asking something of their own.
    func setTypingInAsk(_ isTyping: Bool) {
        session?.userIsTyping = isTyping
    }

    /// The assistant started an answer on its own. It takes the place of the newest answer when that
    /// is the one on the panel, and otherwise leaves the person on the older one they are reading.
    private func automaticAnswerStarted(_ id: UUID) {
        let newestBefore = cards.dropLast().last?.id
        let result = AutoAnswerFollowing.afterAdding(id, shown: selectedCardID, newestBefore: newestBefore)
        selectedCardID = result.shown
        newerAnswerWaiting = result.newerAnswerWaiting
    }

    func selectCard(at index: Int) {
        guard cards.indices.contains(index) else { return }
        selectedCardID = cards[index].id
        if index == cards.count - 1 { newerAnswerWaiting = false }
    }

    func selectPreviousCard() {
        guard let index = currentCardIndex, index > 0 else { return }
        selectCard(at: index - 1)
    }

    func selectNextCard() {
        guard let index = currentCardIndex else { return }
        selectCard(at: index + 1)
    }

    /// Copies the answer on the card. The confirmation is for whoever is looking at the panel: a
    /// shortcut pressed while it is hidden copies quietly, since a toast would show up in the popover.
    func copyCurrentAnswer() {
        guard let card = currentCard, !card.text.isEmpty else { return }
        Opener.copyToPasteboard(card.text)
        if panelPresenter?.isPanelVisible == true { showToast("Answer copied") }
    }

    /// The panel was shown: whatever arrived while it was away is in front of the person now.
    func panelWasShown() {
        hasUnseenAnswer = false
    }

    /// The Mac woke after sleeping for `duration`, too long to resume by itself. The meeting stays
    /// paused; the panel says why when it is opened, and the menu bar's blue dot says so while it is
    /// not, since nothing else would tell the person their call is not being recorded.
    func leftPausedAfterLongSleep(_ duration: TimeInterval) {
        guard phase == .paused else { return }
        longSleepDuration = duration
        if panelPresenter?.isPanelVisible != true { hasUnseenAnswer = true }
    }

    /// A screen recording ended because the Mac slept, while a meeting was live.
    func screenRecordingEndedForSleep() {
        guard phase.isLive else { return }
        screenRecordingStoppedForSleep = true
    }

    func dismissScreenRecordingSleepNotice() {
        screenRecordingStoppedForSleep = false
    }

    private func answerFinished() {
        guard phase.isLive, panelPresenter?.isPanelVisible != true else { return }
        hasUnseenAnswer = true
    }

    func copySignInCommand() {
        Opener.copyToPasteboard("claude")
        showToast("Copied: claude")
    }

    // MARK: Intents: after the meeting

    /// Closes the Done card.
    func dismissFinished() {
        guard phase == .done else { return }
        _ = phase.handle(.dismissed)
        session = nil
        timer = nil
        previewMeeting = nil
        // Closing the card closes the panel, instead of leaving the Ready card in its place.
        panelPresenter?.hidePanel()
        panelPresenter?.phaseDidChange(phase)
    }

    /// Shows the meeting in the Meetings tab, opening the popover if it is closed.
    func openInMeetings(_ entry: MeetingEntry? = nil) {
        if let entry = entry ?? finishedEntry {
            refreshHistory()
            selectedMeetingID = entry.id
        }
        appState.select(.meetings)
        showPopover?()
    }

    func selectMeeting(_ id: String?) {
        selectedMeetingID = id
    }

    func deleteMeeting(_ entry: MeetingEntry) {
        guard isAvailable, !busyEntries.contains(entry.id), streamingSummaries[entry.id] == nil,
              entry.id != session?.folder.name || phase == .idle || phase == .done
        else { return }
        let store = store
        let projects = paths.claudeProjectsDirectory
        // The screen recordings in the folder go with it, and the person is told so.
        let recordings = library.details[entry.id]?.screenRecordings.count ?? entry.meeting.screenRecordings.count
        do {
            // The folder is where the person was invited to keep their own files, so it goes to
            // the Trash and not out of existence.
            try store.delete(entry.folder, claudeProjectsDirectory: projects) { url in
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
            Task { await store.refreshIndex() }
        } catch {
            showToast("Could not move the meeting to the Trash")
            return
        }
        showToast(ScreenRecordingLabels.meetingMovedToTrash(screenRecordings: recordings))
        if selectedMeetingID == entry.id { selectedMeetingID = nil }
        refreshHistory()
    }

    /// Renames the meeting. Its folder keeps its name: renaming it would break links and the
    /// Claude session, which is found by the folder's path.
    func renameMeeting(_ entry: MeetingEntry, to title: String) {
        guard isAvailable else { return }
        // From the document on disk, not from `entry`: the history's copy may be older than a
        // summary written a moment ago, and saving it would put that summary's record back.
        let store = store
        guard var meeting = store.load(entry.folder) else {
            showToast("Could not rename the meeting")
            return
        }
        meeting.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try store.save(meeting, in: entry.folder)
            Task { await store.refreshIndex() }
        } catch {
            showToast("Could not rename the meeting")
            return
        }
        refreshHistory()
    }

    /// Writes the summary of a saved meeting that has none (it was interrupted, or summarising
    /// failed), or writes it again; also how the summary of a meeting just stopped is written. A job
    /// on the saved meeting, in a process of its own: nothing the next recording does touches it.
    /// The text streams into `streamingSummaries`. `announcesWhenReady` is for the meeting that
    /// just ended, whose summary is worth a dot on the menu bar icon when it is there.
    func summarizeNow(_ entry: MeetingEntry, announcesWhenReady: Bool = false) {
        guard isAvailable, !busyEntries.contains(entry.id) else { return }
        busyEntries.insert(entry.id)
        streamingSummaries[entry.id] = ""
        // From Stop, when the meeting that just ended asked for it before it was saved.
        summaryStartedAt[entry.id] = summaryStartedAt[entry.id] ?? Date()
        summaryFailures[entry.id] = nil
        let environment = makeEnvironment()
        summaryTasks[entry.id] = Task {
            // The task already holds `self` until the summary is written, so the publisher may too.
            let publisher = ThrottledPublisher<String> { text in self.streamingSummaries[entry.id] = text }
            var written = false
            do {
                _ = try await MeetingSession.summarize(folder: entry.folder, environment: environment) { publisher.submit($0) }
                publisher.flush()
                written = true
            } catch {
                publisher.flush()
                if !skippedSummaries.contains(entry.id) {
                    summaryFailures[entry.id] = MeetingSession.message(for: error)
                }
            }
            let wasSkipped = skippedSummaries.remove(entry.id) != nil
            busyEntries.remove(entry.id)
            streamingSummaries[entry.id] = nil
            summaryStartedAt[entry.id] = nil
            summaryTasks[entry.id] = nil
            if written, announcesWhenReady { summariesReadyCount += 1 }
            // A toast over the call is the last thing a recording in progress needs.
            if !phase.isLive {
                if written {
                    showToast("Summary written")
                } else if wasSkipped {
                    showToast("Summary skipped")
                } else if let reason = summaryFailures[entry.id] {
                    showToast(reason)
                }
            }
            refreshHistory()
        }
    }

    /// Asks a question about a saved meeting, in its own Claude session. Returns the answer, and
    /// streams it through `onText`.
    func askAbout(
        _ entry: MeetingEntry,
        action: MeetingAction,
        question: String,
        onText: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        guard isAvailable else { throw MeetingSessionError.unavailable }
        busyEntries.insert(entry.id)
        defer { busyEntries.remove(entry.id) }
        return try await MeetingSession.ask(
            folder: entry.folder, action: action, question: question, environment: makeEnvironment(), onText: onText
        )
    }

    /// Opens the meeting's `Open in Claude Code.command`, which resumes its session in Terminal.
    func openInClaudeCode(_ entry: MeetingEntry) {
        guard FileManager.default.fileExists(atPath: entry.folder.launcherFile.path) else {
            showToast("This meeting has no launcher")
            return
        }
        // Written again first, so a meeting made before the launcher could put its session back
        // gets the launcher that can, and Claude Code having removed the session does not matter.
        do {
            try MeetingFolderWriter.writeLauncher(
                for: entry.meeting, in: entry.folder, claudeExecutable: ClaudeCLILocator.locate(),
                claudeProjectsDirectory: paths.claudeProjectsDirectory
            )
        } catch {
            Log.meeting.error("writing the launcher failed: \(Log.describe(error), privacy: .public)")
        }
        NSWorkspace.shared.open(entry.folder.launcherFile)
    }

    func revealInFinder(_ entry: MeetingEntry) {
        NSWorkspace.shared.activateFileViewerSelecting([entry.folder.url])
    }

    func copyResumeCommand(_ entry: MeetingEntry) {
        guard let sessionID = entry.meeting.agent.sessionID else { return }
        Opener.copyToPasteboard(
            ClaudeStreamSession.Configuration.resumeCommand(workingDirectory: entry.folder.url, sessionID: sessionID)
        )
        showToast("Resume command copied")
    }

    // MARK: Intents: setup

    /// Names the next meeting and attaches the calendar event it belongs to, unless the person typed
    /// a title. Every way of starting goes through here: the Ready card, the Meetings tab, a
    /// shortcut. A title that was made up earlier (an hour-old timestamp) or that belonged to an
    /// event now over is made again.
    func prepareDraft(now: Date = Date()) {
        guard phase.canStart else { return }
        let resolution = DraftTitle.resolve(
            title: draft.title,
            event: draft.calendarEvent,
            continuesAMeeting: draft.continuesFrom != nil,
            inProgress: calendarEventInProgress?(now),
            now: now,
            defaultTitle: Self.defaultTitle(at: now)
        )
        draft.title = resolution.title
        draft.calendarEvent = resolution.event
    }

    /// Starts the draft from a calendar event: its title, and the event itself on the meeting.
    func prefillDraft(from event: MeetingCalendarEvent) {
        draft.title = event.title
        draft.calendarEvent = event
    }

    func selectPreset(_ id: UUID?) {
        draft.presetID = id
        guard let preset = presets.first(where: { $0.id == id }) else { return }
        if let language = preset.language { draft.language = language }
        if let party = preset.otherPartyName, !party.isEmpty, draft.otherParty.isEmpty { draft.otherParty = party }
        if let model = preset.model { draft.model = model }
        if preset.recordsScreen { draft.recordsScreen = true }
    }

    func addDraftFiles(_ urls: [URL]) {
        for url in urls where !draft.files.contains(url) { draft.files.append(url) }
    }

    func savePreset(_ preset: MeetingPreset) {
        var preset = preset
        preset.updatedAt = Date()
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
        } else {
            presets.append(preset)
        }
        savePresets()
    }

    func deletePreset(_ id: UUID) {
        presets.removeAll { $0.id == id }
        if draft.presetID == id { draft.presetID = nil }
        if settings.lastMeetingPresetID == id { settings.lastMeetingPresetID = nil }
        savePresets()
    }

    private func savePresets() {
        do {
            try presetStore.save(MeetingPresetsDocument(presets: presets))
        } catch {
            showToast("Could not save the presets")
        }
    }

    /// "Meeting · Fri 27 Nov 14:30", the title of a meeting nobody named.
    static func defaultTitle(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "EEE d MMM HH:mm"
        return DraftTitle.placeholderPrefix + formatter.string(from: date)
    }

    // MARK: History

    /// Reads the meetings folder again, and only reads it. A meeting the last run left half way is
    /// marked once, at launch (`recoverInterruptedMeetings`); doing it here would rewrite the file
    /// of a summary that is being written, which is exactly a meeting in `.summarizing`, and a list
    /// read landing around the job's last save could put the unfinished record over the finished one.
    ///
    /// A call while a scan is running does not start another: the scan that is running cannot be
    /// stopped (it is a blocking read off the main actor), and the callers that stack up when the tab
    /// opens would each run it to the end. One more is asked for instead, which is enough for every
    /// one of them to see what changed before it called.
    func refreshHistory() {
        // Sample content stays: the snapshot renderer has no meetings folder to read.
        guard !isPreview else { return }
        guard historyTask == nil else {
            historyIsStale = true
            return
        }
        let store = store
        historyTask = Task {
            repeat {
                historyIsStale = false
                history = await Task.detached(priority: .utility) {
                    store.list().map { MeetingEntry(folder: $0.folder, meeting: $0.meeting) }
                }.value
            } while historyIsStale
            historyTask = nil
        }
    }

    // MARK: Toast

    func showToast(_ message: String) {
        toast = message
        appState.showToast(message)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: Hotkey results

    /// Records which shortcuts the system refused, so Settings can say "In use" next to them.
    func setShortcutAvailability(_ shortcut: MeetingShortcut, isAvailable: Bool) {
        if isAvailable {
            unavailableShortcuts.remove(shortcut)
        } else {
            unavailableShortcuts.insert(shortcut)
        }
    }

    // MARK: Quit

    /// Stops a live meeting synchronously, for when the app quits.
    func stopImmediately() {
        session?.stopImmediately()
    }

    // MARK: Starting

    private func prepareAndStart(token: Int) async {
        // The folder of a discarded recording is still being removed, and its assistant stopped.
        await discardTask?.value
        guard token == preparationToken else { return }
        let draft = draft
        let capture = capture
        isAskingForMicrophone = true
        let granted = await appState.holdingOpen { await capture.requestMicrophone() }
        isAskingForMicrophone = false
        guard token == preparationToken else { return }
        guard granted else {
            fail(MeetingStartProblem(message: "Microphone access is off.", offersPrivacySettings: true))
            return
        }

        // A model that is not on this Mac yet is downloaded here, where its progress can be shown.
        await preflight.ensureSpeechModel(language: draft.language)
        guard token == preparationToken else { return }

        do {
            let sources = capture.makeSources()
            let session = try MeetingSession(
                request: makeRequest(from: draft),
                environment: makeEnvironment(),
                me: sources.me,
                them: sources.them
            )
            self.session = session
            session.onAnswerFinished = { [weak self] _ in self?.answerFinished() }
            session.onAutomaticAnswer = { [weak self] id in self?.automaticAnswerStarted(id) }
            liveTitle = session.meeting.displayTitle
            speakerNames = session.names
            language = draft.language
            try await session.start()
            guard token == preparationToken else {
                // Cancelled in the moment between the recorder starting and this line.
                _ = await session.endRecording()
                await session.discard()
                return
            }
            timer = RecordingTimer(startedAt: Date())
            if let notice = session.attachmentNotice { showToast(notice) }
            _ = phase.handle(.prepared)
            settings.lastMeetingPresetID = draft.presetID
            settings.meetingLanguage = draft.language
            resetDraft()
            if liveViewsAreVisible { subscribeToSnapshots() }
            panelPresenter?.phaseDidChange(phase)
            // The panel is the live surface, so a recording shows it however it was started (the
            // Ready card, the Meetings tab, the calendar, a shortcut). It does not take keyboard
            // focus: only the Ready card does, and by now the phase is no longer idle.
            panelPresenter?.showPanel()
            // Chosen before Start: the meeting is being recorded now, so this one belongs to it.
            beginPendingScreenRecording()
        } catch {
            // A cancelled attempt has been dealt with, and the screen has moved on.
            guard token == preparationToken else { return }
            session = nil
            fail(MeetingStartProblem(
                message: Self.startMessage(for: error),
                offersPrivacySettings: (error as? DictationError) == .microphoneDenied
            ))
        }
    }

    private func fail(_ problem: MeetingStartProblem) {
        pendingScreen = nil
        startProblem = problem
        _ = phase.handle(.preparationFailed)
        panelPresenter?.phaseDidChange(phase)
    }

    /// What the person reads when a meeting would not start: a line of ours, and the system's own
    /// text in the log.
    private static func startMessage(for error: Error) -> String {
        if (error as? DictationError) == .microphoneDenied { return "Microphone access is off." }
        Log.meeting.error("the meeting could not start: \(Log.describe(error), privacy: .public)")
        switch error {
        case let known as MeetingSessionError: return known.localizedDescription
        case let capture as AudioCaptureError: return capture.failure.line(for: nil)
        case let dictation as DictationError where dictation.failure != nil: return dictation.localizedDescription
        default: return "The meeting could not be started."
        }
    }

    private func makeRequest(from draft: MeetingDraft) -> MeetingSessionRequest {
        let preset = presets.first { $0.id == draft.presetID }
        // A preset's file that has gone missing is not attached, and the person is told so once
        // the meeting starts, instead of the assistant simply not having it.
        let storedFiles = (preset?.files ?? []).map {
            (name: $0.name, url: paths.supportDirectory.appendingPathComponent($0.storedPath))
        }
        let presetFiles = storedFiles.filter { FileManager.default.isReadableFile(atPath: $0.url.path) }.map(\.url)
        let unreadable = storedFiles.filter { !FileManager.default.isReadableFile(atPath: $0.url.path) }.map(\.name)
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let otherParty = draft.otherParty.trimmingCharacters(in: .whitespacesAndNewlines)
        return MeetingSessionRequest(
            title: title.isEmpty ? Self.defaultTitle(at: Date()) : title,
            spokenLanguage: draft.language,
            answerLanguage: settings.meetingAnswerLanguage.resolved(spoken: draft.language),
            otherParty: otherParty.isEmpty ? (preset?.otherPartyName ?? "") : otherParty,
            preset: preset,
            extraContext: draft.extraContext,
            extraAnswerStyle: draft.answerStyle,
            files: presetFiles + draft.files,
            unreadableFiles: unreadable,
            calendarEvent: draft.calendarEvent,
            continuation: continuation(for: draft),
            model: draft.model ?? settings.meetingLiveModel,
            summaryModel: draft.summaryModel ?? settings.meetingSummaryModel,
            answersAutomatically: settings.answersQuestionsAutomatically || preset?.answersQuestionsAutomatically == true
        )
    }

    private func makeEnvironment() -> MeetingSessionEnvironment {
        MeetingSessionEnvironment(
            store: store,
            claudeProjectsDirectory: paths.claudeProjectsDirectory,
            claudeSessionsDirectory: paths.claudeSessionsDirectory,
            claudeExecutable: ClaudeCLILocator.locate(),
            liveModel: settings.meetingLiveModel,
            summaryModel: settings.meetingSummaryModel,
            speechRefiner: speechRefinement?.meetingRefiner()
        )
    }

    private func resetDraft() {
        let presetID = presets.contains { $0.id == settings.lastMeetingPresetID } ? settings.lastMeetingPresetID : nil
        draft = MeetingDraft(
            presetID: presetID,
            language: settings.meetingLanguage,
            model: presets.first { $0.id == presetID }?.model,
            recordsScreen: presets.first { $0.id == presetID }?.recordsScreen ?? false
        )
    }

    private func resetLiveState() {
        turns = []
        volatile = [:]
        isMicrophoneMuted = false
        otherSide = .waiting
        languageSuggestion = nil
        languagesSuggested = []
        sourceNotice = nil
        sourceProblems = SourceProblems()
        restartingSources = []
        selectedCardID = nil
        timer = nil
        previewElapsed = nil
        hasUnseenAnswer = false
        newerAnswerWaiting = false
        longSleepDuration = nil
        screenRecordingStoppedForSleep = false
        levels.reset()
        session = nil
    }

    // MARK: Stopping

    private func perform(_ effect: MeetingPhase.Effect, session: MeetingSession) {
        switch effect {
        case .discard:
            discardTask = Task {
                let wasRemoved = await session.discard()
                // Another recording may have started while the folder was being removed: what it
                // holds is not this one's to clear.
                if self.session === session {
                    self.session = nil
                    timer = nil
                }
                showToast(wasRemoved ? "Recording discarded: too short to keep" : "Kept, because it holds a screen recording")
            }
        case .finish(let summarize):
            isFinalizing = true
            // Finishing takes from a fraction of a second to several, and the summary starts after
            // it. The Done card says it is being written from the moment of Stop, not "There is no
            // summary" for that long.
            let id = session.folder.name
            if summarize { summaryStartedAt[id] = Date() }
            Task {
                await session.finish()
                isFinalizing = false
                let entry = MeetingEntry(folder: session.folder, meeting: session.meeting)
                // The summary is a job on the saved meeting, started now that the meeting is saved.
                if summarize {
                    summarizeNow(entry, announcesWhenReady: true)
                    // A job that did not start must not leave the card waiting for it.
                    if summaryTasks[id] == nil { summaryStartedAt[id] = nil }
                }
                refreshHistory()
            }
        case .reportPreparationFailure, .beginPreparation, .pauseRecorder, .resumeRecorder:
            break
        }
    }

    // MARK: Snapshots

    private func subscribeToSnapshots() {
        guard snapshotTask == nil, let session, phase.isLive else { return }
        let recorder = session.recorder
        snapshotTask = Task { [weak self] in
            for await snapshot in await recorder.snapshots() {
                guard !Task.isCancelled else { break }
                self?.apply(snapshot)
            }
        }
    }

    private func unsubscribeFromSnapshots() {
        snapshotTask?.cancel()
        snapshotTask = nil
    }

    private func apply(_ snapshot: MeetingSnapshot) {
        levels.update(me: snapshot.levels[.me] ?? 0, them: snapshot.levels[.them] ?? 0)
        if snapshot.turns != turns { turns = snapshot.turns }
        if snapshot.volatile != volatile { volatile = snapshot.volatile }
        if snapshot.isMicrophoneMuted != isMicrophoneMuted { isMicrophoneMuted = snapshot.isMicrophoneMuted }
        followRecorder(isPaused: snapshot.isPaused)
        let notice = snapshot.sourceProblems.notice()
        if notice != sourceNotice { sourceNotice = notice }
        if snapshot.sourceProblems != sourceProblems { sourceProblems = snapshot.sourceProblems }
        let status = OtherSideStatus.evaluate(
            heardThem: snapshot.heardThem, microphoneHasSpoken: microphoneHasSpoken, macAudioSeconds: snapshot.macAudioSeconds
        )
        if status != otherSide { otherSide = status }
        if languageSuggestion == nil, !isSwitchingLanguage, !languagesSuggested.contains(language),
           let other = LanguageSuspicion.suggestion(for: language, confidence: snapshot.recognition) {
            languagesSuggested.insert(language)
            languageSuggestion = other
        }
        if snapshot.heardThem { noteMacAudioHeard() }
    }

    // MARK: Preview

    /// Fills the model with sample content, without starting anything. Used only by the snapshot
    /// renderer.
    func applyPreview(
        phase: MeetingPhase,
        title: String,
        elapsed: TimeInterval,
        turns: [SpeakerTurn] = [],
        volatile: [MeetingSpeaker: String] = [:],
        cards: [AnswerCard] = [],
        language: MeetingLanguage = .englishUS,
        otherParty: String = "Ana",
        levels: (me: Float, them: Float) = (0.55, 0.4),
        sourceProblems: SourceProblems = SourceProblems(),
        isMicrophoneMuted: Bool = false,
        otherSide: OtherSideStatus = .heard,
        finished: MeetingEntry? = nil,
        toast: String? = nil,
        longSleep: TimeInterval? = nil,
        answersAutomatically: Bool = false,
        newerAnswerWaiting: Bool = false
    ) {
        isPreview = true
        previewAnswersAutomatically = answersAutomatically
        self.newerAnswerWaiting = newerAnswerWaiting
        self.sourceProblems = sourceProblems
        sourceNotice = sourceProblems.notice()
        self.isMicrophoneMuted = isMicrophoneMuted
        self.otherSide = otherSide
        self.phase = phase
        liveTitle = title
        previewElapsed = elapsed
        self.turns = turns
        self.volatile = volatile
        previewCards = cards
        selectedCardID = cards.last?.id
        self.language = language
        speakerNames = SpeakerNames(me: "Me", them: otherParty)
        self.levels.update(me: levels.me, them: levels.them)
        previewMeeting = finished
        self.toast = toast
        longSleepDuration = longSleep
        startProblem = nil
    }

    /// Shows a summary as being written for `entry`, `elapsed` seconds in. Used only by the snapshot
    /// renderer; with no entry it clears what an earlier scene set.
    func applyPreviewSummary(for entry: MeetingEntry?, text: String = "", elapsed: TimeInterval = 0) {
        isPreview = true
        summaryStartedAt = [:]
        streamingSummaries = [:]
        busyEntries = []
        guard let entry else { return }
        summaryStartedAt[entry.id] = Date().addingTimeInterval(-elapsed)
        streamingSummaries[entry.id] = text
        busyEntries.insert(entry.id)
    }

    /// Replaces the history with sample meetings. Used only by the snapshot renderer.
    func applyPreviewHistory(_ entries: [MeetingEntry]) {
        isPreview = true
        history = entries
    }
}

/// What the view model needs from the window that shows the panel.
@MainActor
protocol MeetingPanelPresenting: AnyObject {
    var isPanelVisible: Bool { get }
    func showPanel()
    func hidePanel()
    /// Makes the panel the key window so the ask field can take typing.
    func focusPanelForTyping()
    /// The phase changed: the panel may need another size or content.
    func phaseDidChange(_ phase: MeetingPhase)
}
