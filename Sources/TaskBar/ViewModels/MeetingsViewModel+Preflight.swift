import AppKit
@preconcurrency import AVFoundation
import Observation
import Speech
import TaskBarCore

/// What the Ready card's preflight knows: whether the microphone is allowed, whether the Mac's
/// audio could be heard, whether the speech model is on this Mac, whether Claude Code is installed.
///
/// A separate small object, owned by `MeetingsViewModel`, so that the checks and their state
/// (a sound check that takes seconds, a download that takes minutes) live in one place and the
/// meeting view model itself stays about the meeting.
@MainActor
@Observable
final class MeetingPreflightModel {
    private enum Key {
        static let macAudioHeardAt = "meetingMacAudioHeardAt"
        static let speakersHintShown = "meetingSpeakersHintShown"
        static let speechModelsRequested = "meetingSpeechModelsRequested"
    }

    private(set) var microphone = MicrophoneAccess.notAsked
    private(set) var speechModel = SpeechModelState.unknown
    /// The language `speechModel` was looked up for: a model state is only about one language, and
    /// is not shown for another.
    private(set) var speechModelLanguage: MeetingLanguage?
    private(set) var claudePath: String?
    private(set) var claudeSignIn = ClaudeSignIn.unknown
    private(set) var screen = ScreenAccess.notAllowed
    private(set) var macAudio = MacAudioState.untested
    /// What the latest sound check concluded, for the line that offers it during a meeting.
    private(set) var latestVerdict: SoundCheckVerdict?
    /// The one-time hint about speakers, until it is dismissed.
    private(set) var speakersHint: String?
    /// The checks have run at least once. Until then the card shows nothing, so a panel that
    /// has not looked yet never flashes rows it is about to take back.
    private(set) var hasLoaded = false

    /// Called when a row's text or the number of rows may have changed, so the window can resize.
    @ObservationIgnored var onItemsChanged: (() -> Void)?
    @ObservationIgnored private var defaults = UserDefaults.standard
    @ObservationIgnored private var hasNotedHeardThisRun = false
    @ObservationIgnored private var microphoneWatcher: Task<Void, Never>?

    /// Points the model at the app's preferences and reads what an earlier run remembered.
    func configure(defaults: UserDefaults) {
        self.defaults = defaults
        let heardAt = defaults.double(forKey: Key.macAudioHeardAt)
        if heardAt > 0 { macAudio = .heard(Date(timeIntervalSince1970: heardAt)) }
    }

    func inputs(language: MeetingLanguage) -> PreflightInputs {
        PreflightInputs(
            microphone: microphone, macAudio: macAudio,
            speechModel: speechModelLanguage == language ? speechModel : .unknown,
            language: language, claudePath: claudePath, screen: screen, claudeSignIn: claudeSignIn
        )
    }

    private func setSpeechModel(_ state: SpeechModelState, for language: MeetingLanguage) {
        speechModel = state
        speechModelLanguage = language
    }

    // MARK: Checking

    /// Looks at everything that can be looked at without asking the system for anything.
    func refresh(language: MeetingLanguage) async {
        microphone = Self.microphoneAccess()
        if CGPreflightScreenCaptureAccess() {
            screen = .allowed
        } else if screen == .allowed {
            screen = .notAllowed
        }
        let claude = ClaudeCLILocator.locate()
        claudePath = claude.map { ($0.path as NSString).abbreviatingWithTildeInPath }
        hasLoaded = true
        onItemsChanged?()
        // Quick, and asked of the CLI itself. Done beside the speech model, which can take longer.
        async let signIn: ClaudeSignIn = {
            guard let claude else { return .unknown }
            return await ClaudeSignInProbe.check(executable: claude)
        }()
        await refreshSpeechModel(language: language)
        claudeSignIn = await signIn
        onItemsChanged?()
    }

    /// Asks the system for Screen Recording, which shows its prompt. Only ever from the Allow
    /// button: asking during a call would put the prompt over it.
    func requestScreen() {
        screen = CGRequestScreenCaptureAccess() ? .allowed : .requested
        onItemsChanged?()
    }

    // MARK: First run

    /// The first time the Meetings tab or the Ready card is seen for a language on macOS 26, starts
    /// the download of its speech model, so the first recording does not begin with minutes of
    /// waiting. It is the only work the app does unasked: one request for one model, made once
    /// per language and remembered, so a person who stopped it is not asked again by the app.
    func downloadSpeechModelOnce(language: MeetingLanguage) async {
        guard #available(macOS 26.0, *) else { return }
        var requested = Set(defaults.stringArray(forKey: Key.speechModelsRequested) ?? [])
        guard speechModelLanguage == language, case .notInstalled = speechModel, !requested.contains(language.rawValue) else { return }
        requested.insert(language.rawValue)
        defaults.set(requested.sorted(), forKey: Key.speechModelsRequested)
        await downloadSpeechModel(language: language)
    }

    /// Makes sure the model of `language` is on this Mac before a recording starts, so the wait is
    /// a step the card names, with its progress, and not a silent "Getting ready…". A model that
    /// cannot be downloaded is left for the recorder, which says why when it starts.
    func ensureSpeechModel(language: MeetingLanguage) async {
        guard #available(macOS 26.0, *) else { return }
        await refreshSpeechModel(language: language)
        switch speechModel {
        case .notInstalled, .failed:
            await downloadSpeechModel(language: language)
        case .downloading:
            // Started by the first run or the Download button: wait for it, and show it.
            while case .downloading = speechModel, speechModelLanguage == language {
                try? await Task.sleep(for: .milliseconds(300))
            }
        default:
            break
        }
    }

    func refreshSpeechModel(language: MeetingLanguage) async {
        // A download in progress is what the row says, for the language it is downloading.
        if case .downloading = speechModel, speechModelLanguage == language { return }
        guard #available(macOS 26.0, *) else {
            setSpeechModel(.unsupported, for: language)
            return
        }
        setSpeechModel(await Self.speechModelState(for: language), for: language)
        onItemsChanged?()
    }

    @available(macOS 26.0, *)
    private static func speechModelState(for language: MeetingLanguage) async -> SpeechModelState {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) else { return .unsupported }
        let transcriber = AnalyzerPipeline.makeTranscriber(locale: locale, configuration: .meeting)
        switch await AssetInventory.status(forModules: [transcriber]) {
        case .unsupported: return .unsupported
        case .supported: return .notInstalled
        case .downloading: return .downloading(nil)
        case .installed: return .installed
        @unknown default: return .unknown
        }
    }

    static func microphoneAccess() -> MicrophoneAccess {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .denied
        }
    }

    // MARK: Microphone

    /// Asks the system, which shows its prompt the first time.
    func requestMicrophone() async {
        _ = await DictationPermissions.requestMicrophone()
        microphone = Self.microphoneAccess()
        onItemsChanged?()
    }

    /// After sending the person to System Settings: looks every second, for two minutes, for the
    /// switch to be turned on, so the row clears itself without a refresh button.
    func watchMicrophone() {
        microphoneWatcher?.cancel()
        microphoneWatcher = Task { [weak self] in
            for _ in 0..<120 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                let access = Self.microphoneAccess()
                if access != self.microphone {
                    self.microphone = access
                    self.onItemsChanged?()
                }
                if access == .allowed { return }
            }
        }
    }

    // MARK: Sound check

    var isCheckingSound: Bool {
        if case .checking = macAudio { return true }
        return false
    }

    /// Plays a short sound from another process and listens to the Mac's audio output. Takes a
    /// few seconds, and longer the first time, while macOS asks for permission.
    func runSoundCheck() async {
        guard !isCheckingSound else { return }
        guard #available(macOS 14.2, *) else {
            macAudio = .blocked(.couldNotStart("Capturing the Mac's audio needs macOS 14.2 or later."))
            onItemsChanged?()
            return
        }
        macAudio = .checking(isListening: false)
        latestVerdict = nil
        onItemsChanged?()

        let report = await SoundCheck.run(onListening: { [weak self] in self?.soundCheckIsListening() })
        let verdict = report.verdict
        latestVerdict = verdict
        if verdict.isHeard {
            rememberHeard(at: Date())
        } else {
            macAudio = .blocked(verdict)
            // Silence is what a revoked permission looks like, so an earlier success no longer stands.
            if case .silent = verdict { defaults.removeObject(forKey: Key.macAudioHeardAt) }
        }
        onItemsChanged?()
    }

    private func soundCheckIsListening() {
        macAudio = .checking(isListening: true)
        onItemsChanged?()
    }

    /// A meeting heard the other side: the Mac's audio works, whatever a test said before.
    func noteMacAudioHeard() {
        guard !hasNotedHeardThisRun, !isCheckingSound else { return }
        hasNotedHeardThisRun = true
        rememberHeard(at: Date())
        onItemsChanged?()
    }

    private func rememberHeard(at date: Date) {
        macAudio = .heard(date)
        defaults.set(date.timeIntervalSince1970, forKey: Key.macAudioHeardAt)
    }

    // MARK: Speech model

    func downloadSpeechModel(language: MeetingLanguage) async {
        guard #available(macOS 26.0, *) else { return }
        if case .downloading = speechModel, speechModelLanguage == language { return }
        do {
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) else {
                setSpeechModel(.unsupported, for: language)
                onItemsChanged?()
                return
            }
            let transcriber = AnalyzerPipeline.makeTranscriber(locale: locale, configuration: .meeting)
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
                // Nothing to download: it is installed.
                await refreshSpeechModel(language: language)
                return
            }
            setSpeechModel(.downloading(nil), for: language)
            onItemsChanged?()
            let progress = request.progress
            let poller = Task { [weak self] in
                while !Task.isCancelled {
                    let fraction = progress.isIndeterminate || progress.totalUnitCount <= 0 ? nil : progress.fractionCompleted
                    self?.setSpeechModel(.downloading(fraction), for: language)
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            defer { poller.cancel() }
            try await request.downloadAndInstall()
            poller.cancel()
            setSpeechModel(.installed, for: language)
        } catch {
            Log.meeting.error("the speech model download failed: \(Log.describe(error), privacy: .public)")
            setSpeechModel(.failed(SourceFailure.speechModelDownload.line(for: nil)), for: language)
        }
        onItemsChanged?()
    }

    // MARK: Speakers

    /// Called when a recording starts: once in the life of the app, if the Mac's own speakers are
    /// playing the call, says that the microphone will hear it too.
    func recordingDidStart() {
        speakersHint = nil
        latestVerdict = nil
        guard !defaults.bool(forKey: Key.speakersHintShown), AudioDevices.defaultOutputIsBuiltInSpeaker() else { return }
        defaults.set(true, forKey: Key.speakersHintShown)
        speakersHint = MeetingPreflight.speakersHint
    }

    func dismissSpeakersHint() {
        speakersHint = nil
    }

    // MARK: Preview

    /// Fills the model with a made-up state, without checking anything. Used only by the snapshot
    /// renderer.
    func applyPreview(_ inputs: PreflightInputs, latestVerdict: SoundCheckVerdict? = nil, speakersHint: String? = nil) {
        microphone = inputs.microphone
        screen = inputs.screen
        claudeSignIn = inputs.claudeSignIn
        macAudio = inputs.macAudio
        setSpeechModel(inputs.speechModel, for: inputs.language)
        claudePath = inputs.claudePath
        self.latestVerdict = latestVerdict
        self.speakersHint = speakersHint
        hasLoaded = true
    }
}

// MARK: - The view model's side

extension MeetingsViewModel {
    /// The rows of the preflight card for the language of the meeting about to start.
    var preflightItems: [PreflightItem] {
        MeetingPreflight.items(for: preflight.inputs(language: draft.language))
    }

    /// The Ready card shows its preflight while something wants attention, and only before a
    /// recording: during one, the panel has its own hints.
    var showsPreflight: Bool {
        (phase.canStart || phase == .preparing) && preflight.hasLoaded && MeetingPreflight.isNeeded(preflightItems)
    }

    /// The extra height the Ready card needs for its preflight.
    var preflightHeight: Double {
        showsPreflight ? MeetingPreflight.height(of: preflightItems) : 0
    }

    /// The start problem the card shows as a banner of its own. A microphone problem is already
    /// a row of the preflight, with its button, so it is not said twice.
    var visibleStartProblem: MeetingStartProblem? {
        guard let problem = startProblem else { return nil }
        return problem.offersPrivacySettings && (showsPreflight || blockingPreflightItem != nil) ? nil : problem
    }

    /// Looks at what can be looked at. Called whenever the Ready card or the Meetings tab is about
    /// to be seen, which is also when the speech model of the language starts downloading if this
    /// is the first time.
    func refreshPreflight() {
        guard isAvailable else { return }
        preflight.onItemsChanged = { [weak self] in self?.preflightItemsChanged() }
        let language = draft.language
        Task {
            await preflight.refresh(language: language)
            await preflight.downloadSpeechModelOnce(language: language)
        }
    }

    /// What a recording that is getting ready is waiting for.
    var preparationStep: PreparationStep {
        PreparationStep.current(
            isAskingForMicrophone: isAskingForMicrophone,
            speechModel: preflight.speechModelLanguage == draft.language ? preflight.speechModel : .unknown,
            language: draft.language
        )
    }

    /// The microphone row when it is the one thing standing in the way, for the Meetings tab's start
    /// card: with its button, before anyone presses Start.
    var blockingPreflightItem: PreflightItem? {
        guard phase.canStart, preflight.hasLoaded else { return nil }
        return preflightItems.first { $0.isRequired && $0.state == .needsAction }
    }

    func perform(_ action: PreflightAction) {
        preflight.onItemsChanged = { [weak self] in self?.preflightItemsChanged() }
        let language = draft.language
        switch action {
        case .allowMicrophone:
            Task { await preflight.requestMicrophone() }
        case .openMicrophoneSettings:
            Opener.openSystemSettings(pane: PrivacyPane.microphone)
            preflight.watchMicrophone()
        case .soundCheck:
            runSoundCheck()
        case .openSystemAudioSettings:
            Opener.openSystemSettings(pane: PrivacyPane.systemAudio)
        case .downloadSpeechModel:
            Task { await preflight.downloadSpeechModel(language: language) }
        case .allowScreen:
            preflight.requestScreen()
        case .openScreenSettings:
            Opener.openSystemSettings(pane: PrivacyPane.screenRecording)
        case .copySignInCommand:
            copySignInCommand()
        }
    }

    /// Plays a short sound and listens for it. Only ever started by a click: nothing in a meeting
    /// plays a sound by itself.
    func runSoundCheck() {
        guard isAvailable else { return }
        preflight.onItemsChanged = { [weak self] in self?.preflightItemsChanged() }
        Task { await preflight.runSoundCheck() }
    }

    /// During a meeting: the microphone has produced speech and the Mac's audio has been silent for
    /// the minute that makes the panel say so, and nobody is speaking right now, so a sound check
    /// will not talk over anyone.
    var offersSoundCheckDuringMeeting: Bool {
        guard phase.isLive, !preflight.isCheckingSound else { return false }
        return SoundCheckJudge.offersCheckDuringMeeting(
            otherSide: otherSide,
            microphoneHasSpoken: microphoneHasSpoken,
            someoneIsSpeaking: volatile.values.contains { !$0.isEmpty }
        )
    }

    /// A recording has started.
    func recordingDidStart() {
        preflight.recordingDidStart()
        hints.recordingDidStart(displayCount: DisplayProbe.displays().count)
    }

    /// The Mac's audio was heard during a meeting.
    func noteMacAudioHeard() {
        preflight.noteMacAudioHeard()
    }

    /// The file of the screenshot a card was asked with, inside the live meeting's folder.
    func screenshotURL(for card: AnswerCard) -> URL? {
        guard let path = card.screenshotPath, let session else { return nil }
        return session.folder.resolve(relativePath: path)
    }

    /// Asks the window to take the new number of rows into account.
    private func preflightItemsChanged() {
        guard phase.canStart || phase == .preparing else { return }
        panelPresenter?.phaseDidChange(phase)
    }

    /// Fills the preflight with a made-up state. Used only by the snapshot renderer.
    func applyPreviewPreflight(
        _ inputs: PreflightInputs, latestVerdict: SoundCheckVerdict? = nil, speakersHint: String? = nil
    ) {
        preflight.applyPreview(inputs, latestVerdict: latestVerdict, speakersHint: speakersHint)
    }
}
