import AppKit
import Observation
import TaskBarCore

/// What the screen recorder needs to know of the meeting side, and nothing else.
///
/// The two are independent and can run together in any order. A recording that starts while a
/// meeting is recorded belongs to it, so the recorder asks which meeting that is, and says which
/// file belongs to it; the meeting, for its part, asks the recorder to finish before it saves
/// (`MeetingsViewModel.beforeRecordingEnds`).
struct ScreenRecordingMeetingLink {
    /// The meeting being recorded now, with its folder, or nil.
    var liveMeeting: @MainActor () -> LiveMeetingRecording? = { nil }
    /// Records a finished screen recording in the meeting's document. False when the meeting cannot
    /// take it: it is no longer the one being recorded.
    var attach: @MainActor (_ entry: MeetingScreenRecording, _ meetingID: UUID) -> Bool = { _, _ in false }
    /// Records, in a meeting that was already saved, a recording that finished after it: in its
    /// document, and in its transcript when the video's place on it is known. False when it could not
    /// be written, which is logged; the file is in the meeting's folder either way.
    var attachToSaved: @MainActor (_ entry: MeetingScreenRecording, _ folder: MeetingFolder) -> Bool = { _, _ in false }
    /// What the meeting assistant is doing, so that what the screen recorder plays is not heard by it.
    var meetingPhase: @MainActor () -> MeetingPhase = { .idle }
    /// Forgets the entry for a file that went to the Trash.
    var forget: @MainActor (_ file: URL, _ folderName: String) -> Void = { _, _ in }
    /// The folder meetings are saved in, which holds the recordings that belong to them.
    var meetingsRoot: @MainActor () -> URL = { FileManager.default.temporaryDirectory }
    /// The store the meetings are in, to make the folder a recording is written to. It is a value, so
    /// the disk is touched off the main thread.
    var store: @MainActor () -> MeetingStore? = { nil }
    /// Opens a meeting in the Meetings tab.
    var openMeeting: @MainActor (_ folderName: String) -> Void = { _ in }
    /// Says, to the meeting being recorded if there is one, that the Mac's sleep ended a recording.
    /// Banners are silenced during a meeting, so its panel is where the person finds out.
    var endedForSleep: @MainActor () -> Void = {}
}

/// Everything the screen recorder's interface reads and does: the Meetings tab's control and list,
/// the popover's strip, the menu bar's stop icon, the shortcut and the menus all bind to this.
///
/// It owns the phase of the recording (through `ScreenRecordingPhase`'s reducer), the picker, the
/// recorder and the last result. One `toggle()` serves the shortcut, the menu and the stop icon.
/// Nothing here polls: while idle it holds no timer and no task, and while recording the interface
/// reads the elapsed time from a date.
///
/// Recording the screen needs macOS 15. Below it `isAvailable` is false and every intent does
/// nothing.
@MainActor
@Observable
final class ScreenRecordingViewModel {
    // MARK: State

    let isAvailable: Bool
    private(set) var phase = ScreenRecordingPhase.idle {
        didSet { if phase != oldValue { onPhaseChange?(phase) } }
    }
    /// What is being recorded: a display, an application or "Region".
    private(set) var subject = ""
    /// When capture began, for the elapsed time. Nil before it has.
    private(set) var startedAt: Date?
    /// The recording that runs belongs to the meeting being recorded, and stops with it.
    private(set) var belongsToMeeting = false
    /// The number the countdown shows now, while it runs.
    private(set) var countdownRemaining: Int?
    /// Why a recording could not start. The banner shows it until it is dismissed or another starts.
    private(set) var problem: ScreenRecordingProblem?
    /// What the last recording that ended came to, for the Meetings tab.
    private(set) var lastOutcome: ScreenRecordingOutcome?
    /// Another application has the shortcut. Settings says "In use" beside it.
    var shortcutIsUnavailable = false
    var pauseShortcutIsUnavailable = false

    // MARK: State: the list

    private(set) var isShowingList = false
    private(set) var items: [ScreenRecordingItem] = []
    private(set) var isLoadingItems = false
    /// Lengths read from the files of the rows that were on screen, by item id.
    private(set) var durations: [String: TimeInterval] = [:]
    /// What the rows say about how a recording ended, until the list is next opened.
    private(set) var rowNotes: [String: String] = [:]

    // MARK: Collaborators

    @ObservationIgnored let settings: SettingsStore
    @ObservationIgnored let paths: AppPaths
    @ObservationIgnored let appState: AppState
    @ObservationIgnored var meetingLink = ScreenRecordingMeetingLink()
    /// The recorder for a recording. Only a developer command changes it.
    @ObservationIgnored var makeRecorder: ScreenRecorderFactory = ScreenRecorders.live
    /// Called when the phase changes: the app environment keeps the stop icon in step with it.
    @ObservationIgnored var onPhaseChange: (@MainActor (ScreenRecordingPhase) -> Void)?
    /// Says something with a banner. Set by the app environment, which owns the notifier and knows
    /// whether a meeting is being recorded.
    @ObservationIgnored var notify: (@MainActor (_ title: String, _ body: String) -> Void)?
    /// Opens the popover on the Meetings tab, for what only a notice there can say.
    @ObservationIgnored var showMeetingsTab: (@MainActor () -> Void)?
    /// Closes the popover before the picker opens, pinned or not.
    @ObservationIgnored var hidePopover: (@MainActor () -> Void)?
    /// Takes Escape for as long as a countdown runs and gives it back after, so that it can be given
    /// up from any app without a window taking the keyboard. Set by the app environment, which owns
    /// the hot keys. Told `true` when the countdown begins and `false` when it ends, however it ends.
    @ObservationIgnored var holdsEscapeForCountdown: (@MainActor (_ holds: Bool) -> Void)?
    /// Answers the picker with a choice, or with none for one that was closed, instead of showing it.
    /// Only a developer command sets it.
    @ObservationIgnored var choiceForCommand: (@MainActor () -> CaptureChoice?)?
    /// Shows a recording the person just ended in Finder. Only a developer command changes it.
    @ObservationIgnored var revealInFinder: @MainActor (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }

    /// Kept for as long as the app runs: a picker released while it is on screen never reports.
    @ObservationIgnored let picker = CapturePickerController()
    /// The number that counts down in the middle of the chosen display. Made and closed for each
    /// countdown: nothing of it exists the rest of the time.
    @ObservationIgnored let countdownWindow = RecordingCountdownController()
    /// The window that plays a recording from a line of a meeting's transcript. Nothing of it exists
    /// until a line is played, and nothing is left when it is closed.
    @ObservationIgnored let player: RecordingPlayerController
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var countdownToken = 0
    @ObservationIgnored private var run: Run?
    /// Identifies the picker that is on screen, so one that was closed and reports late is ignored.
    @ObservationIgnored private var pickerToken = 0
    /// The meeting the picker's note ("saved with the meeting in progress") was written for. Asked
    /// when that meeting stops, by which time the meeting no longer says it is being recorded.
    @ObservationIgnored private var pickerMeetingID: UUID?
    @ObservationIgnored private var pickerTask: Task<Void, Never>?
    /// Set while the picker is open for a meeting that is about to start (`chooseForMeeting`). What is
    /// chosen is handed back instead of being recorded: the meeting starts first.
    @ObservationIgnored private var meetingChoice: (@MainActor (MeetingScreenStart.Choice, CaptureChoice?) -> Void)?
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    @ObservationIgnored private var pendingRowNotes: [String: String] = [:]
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var listIsStale = false
    @ObservationIgnored private var previewElapsed: TimeInterval?
    @ObservationIgnored private var previewProgress: Double?

    /// How long the picker waits after the popover or a menu was asked to close, so that it opens
    /// over a quiet screen and does not lose the keyboard to what is still going away.
    private static let pickerDelay: Duration = .milliseconds(150)

    init(settings: SettingsStore, paths: AppPaths, appState: AppState) {
        self.settings = settings
        self.paths = paths
        self.appState = appState
        isAvailable = ScreenRecorders.isSupported
        player = RecordingPlayerController(settings: settings)
    }

    // MARK: Derived state

    /// Where recordings made on their own are saved.
    var recordingsFolder: URL { settings.recordingsDirectory(default: paths.recordingsDirectory) }

    /// The picker is on screen. Nothing of ours may take the keyboard from it meanwhile.
    var isPickerPresented: Bool { picker.isPresented }

    /// What has been recorded so far, with the pauses taken out: the length of the file so far, which
    /// stands still while the recording is paused. It is the recorder's to say, because the time
    /// since it started is not it.
    func elapsed() -> TimeInterval {
        if let previewElapsed { return previewElapsed }
        guard let run, run.startedAt != nil else { return 0 }
        return max(run.recorder.recordedSeconds, 0)
    }

    func timerText() -> String {
        TranscriptMarkdown.timecode(elapsed())
    }

    /// The recording is paused, or was asked to be while the recorder still starts and will begin so.
    var isPaused: Bool { phase == .paused || (phase == .starting && run?.wantsPaused == true) }

    /// What the strip and the control say is being recorded.
    var stripTitle: String { ScreenRecordingLabels.stripTitle(for: phase) }

    /// How far making the file has got (0 to 1) while it is being finished, or nil when that is not
    /// known. Read from the recorder, which keeps it for exactly that; a view that shows it asks
    /// twice a second and only while the file is being finished.
    var finishingProgress: Double? {
        if let previewProgress { return previewProgress }
        return phase == .finishing ? run?.recorder.finishingProgress : nil
    }

    // MARK: Intents: starting and stopping

    /// The shortcut, "Record Screen…" or "Stop Screen Recording" in the menu, and the stop icon.
    func toggle() {
        guard isAvailable else { return }
        for effect in phase.handle(.toggleRequested) { perform(effect) }
    }

    /// Opens the picker when nothing is recording, and does nothing otherwise: it never stops a
    /// recording, which is what makes it the right action for a link, a button and a menu item
    /// that only offer to start one.
    func showPicker() {
        guard phase == .idle else { return }
        toggle()
    }

    /// A Stop button: the same as `toggle()` while recording, and nothing otherwise.
    func stop() {
        guard isAvailable else { return }
        for effect in phase.handle(.stopRequested) { perform(effect) }
    }

    /// Leaves out what happens from now until `resume()`. The meeting, if the recording belongs to
    /// one, is a separate thing and goes on.
    func pause() {
        guard isAvailable else { return }
        for effect in phase.handle(.pauseRequested) { perform(effect) }
    }

    func resume() {
        guard isAvailable else { return }
        for effect in phase.handle(.resumeRequested) { perform(effect) }
    }

    /// The pause button, the menu item and the shortcut.
    func togglePause() {
        if isPaused { resume() } else { pause() }
    }

    /// Starts a recording of `choice` as the picker would have: the same steps, minus the overlay.
    /// For developer commands, which cannot click.
    /// With a `countdown` the number counts first, as it does after the picker when Settings asks for
    /// it. A recording started with a meeting in one gesture and by a developer command has none.
    ///
    /// - Returns: Whether it began. It does not when another recording runs or is being set up.
    @discardableResult
    func record(_ choice: CaptureChoice, countdown: RecordingCountdown = .off) -> Bool {
        guard isAvailable, phase == .idle else { return false }
        _ = phase.handle(.toggleRequested)
        chosen(choice, countdown: countdown, meetingID: nil)
        return true
    }

    /// Opens the picker for a meeting that is about to start, and hands back what was chosen. Nothing
    /// is recorded here and there is no countdown: the meeting starts, and when it is being recorded
    /// the recording begins and belongs to it. Closing the picker, or Screen Recording being off,
    /// hands back why, and nothing begins.
    func chooseForMeeting(_ completion: @escaping @MainActor (MeetingScreenStart.Choice, CaptureChoice?) -> Void) {
        guard isAvailable, phase == .idle else {
            completion(.cancelled, nil)
            return
        }
        meetingChoice = completion
        toggle()
    }

    private func finishMeetingChoice(_ choice: MeetingScreenStart.Choice, _ capture: CaptureChoice?) {
        let completion = meetingChoice
        meetingChoice = nil
        completion?(choice, capture)
    }

    /// Gives a countdown up, as Esc does. Nothing else: a recording that has started is not stopped
    /// by it, so a stray Escape cannot end one.
    func cancelCountdown() {
        guard phase == .countingDown else { return }
        stop()
    }

    func dismissProblem() {
        problem = nil
    }

    func dismissOutcome() {
        lastOutcome = nil
    }

    /// Shows the file of the last recording in Finder.
    func revealLast() {
        guard let file = lastOutcome?.file else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    private func perform(_ effect: ScreenRecordingPhase.Effect) {
        switch effect {
        case .showPicker: beginPicking()
        case .closePicker: closePicker()
        case .beginStopping: if let run { beginStopping(run) }
        case .cancelCountdown: endCountdown()
        case .pauseRecorder: if let run { setPaused(true, for: run) }
        case .resumeRecorder: if let run { setPaused(false, for: run) }
        }
    }

    /// Carries the latest request to the recorder, one step at a time. A pause and a resume that
    /// arrive close together are applied in the order they were asked and the last one wins, which a
    /// task for each could not promise.
    private func setPaused(_ wantsPaused: Bool, for run: Run) {
        run.wantsPaused = wantsPaused
        guard run.pauseWorker == nil else { return }
        run.pauseWorker = Task { [weak run] in
            var applied = run?.recorder.isPaused ?? false
            while let run, !run.isConcluded, run.finishTask == nil, run.wantsPaused != applied {
                applied = run.wantsPaused
                if applied { await run.recorder.pause() } else { await run.recorder.resume() }
            }
            run?.pauseWorker = nil
        }
    }

    // MARK: The picker

    private func beginPicking() {
        // Screen Recording off: say so, in words, once. Showing the picker only to fail after a
        // choice has been made would be worse.
        do {
            try ScreenCapturer.requestAccessIfNeeded()
        } catch {
            _ = phase.handle(.pickerCancelled)
            let problem = ScreenRecordingProblem(failure: .notPermitted)
            report(problem)
            finishMeetingChoice(.notAllowed(problem.message), nil)
            return
        }
        problem = nil
        pickerToken += 1
        let token = pickerToken
        // The popover and the menu that asked for this are still going away; the picker opens over a
        // quiet screen, and the keyboard goes to it.
        hidePopover?()
        pickerTask?.cancel()
        pickerTask = Task { [weak self] in
            try? await Task.sleep(for: Self.pickerDelay)
            guard !Task.isCancelled, let self, self.phase == .choosing, token == self.pickerToken else { return }
            self.presentPicker(token: token)
        }
    }

    private func presentPicker(token: Int) {
        // A developer command answers the picker itself, since it cannot click: through the same
        // completion the real one reports to.
        if let scripted = choiceForCommand {
            Task { [weak self] in
                guard let self else { return }
                pickerFinished(scripted(), memory: settings.screenPickerMemory, token: token)
            }
            return
        }
        let meetingID = meetingLink.liveMeeting()?.id
        let request = CapturePickerController.Request(
            memory: settings.screenPickerMemory,
            capturesMicrophone: settings.screenRecordingMicrophone,
            capturesSystemAudio: settings.screenRecordingMacAudio,
            note: meetingChoice != nil
                ? MeetingScreenStart.pickerNote
                : ScreenRecordingPlacement.pickerNote(meetingIsLive: meetingID != nil)
        )
        pickerMeetingID = meetingID
        let presented = picker.present(request) { [weak self] choice, memory in
            self?.pickerFinished(choice, memory: memory, token: token)
        }
        if !presented {
            pickerMeetingID = nil
            _ = phase.handle(.pickerCancelled)
            finishMeetingChoice(.cancelled, nil)
        }
    }

    private func closePicker() {
        finishMeetingChoice(.cancelled, nil)
        pickerToken += 1
        pickerMeetingID = nil
        pickerTask?.cancel()
        pickerTask = nil
        if picker.isPresented { picker.cancel() }
    }

    private func pickerFinished(_ choice: CaptureChoice?, memory: CaptureSelection.Memory, token: Int) {
        // What the person arranged is kept, whether they went on or not.
        settings.screenPickerMemory = memory
        guard token == pickerToken, phase == .choosing else { return }
        let meetingID = pickerMeetingID
        pickerMeetingID = nil
        guard let choice else {
            _ = phase.handle(.pickerCancelled)
            finishMeetingChoice(.cancelled, nil)
            return
        }
        settings.screenRecordingMicrophone = choice.capturesMicrophone
        settings.screenRecordingMacAudio = choice.capturesSystemAudio
        if meetingChoice != nil {
            // Nothing records yet: the meeting starts first, and the recording begins with it.
            _ = phase.handle(.pickerCancelled)
            finishMeetingChoice(.chosen, choice)
            return
        }
        chosen(choice, countdown: settings.screenRecordingCountdown, meetingID: meetingID)
    }

    // MARK: Starting

    /// - Parameter meetingID: The meeting the picker said the recording would be saved with, which a
    ///   countdown remembers so that it is given up if that meeting stops before it ends.
    private func chosen(_ choice: CaptureChoice, countdown: RecordingCountdown, meetingID: UUID?) {
        guard countdown.isOn else {
            _ = phase.handle(.pickerChose)
            startRecording(choice)
            return
        }
        _ = phase.handle(.pickerChoseWithCountdown)
        pickerMeetingID = meetingID
        beginCountdown(choice, countdown)
    }

    // MARK: The countdown

    /// Counts down on the chosen display, one number a second, then closes the number, gives the
    /// window server a moment to let go of it, and starts: the number is never in the recording. The
    /// task sleeps between numbers and holds nothing else; it ends with the countdown.
    private func beginCountdown(_ choice: CaptureChoice, _ countdown: RecordingCountdown) {
        countdownToken += 1
        let token = countdownToken
        let display = RecordingCountdown.display(
            for: choice.target,
            windowFrame: { if case .window(let id) = choice.target { RecordingCountdownController.frame(ofWindow: id) } else { nil } }(),
            in: CaptureCatalog.displays()
        )
        holdsEscapeForCountdown?(true)
        countdownTask = Task { [weak self] in
            for remaining in countdown.steps {
                guard let self, token == self.countdownToken, self.phase == .countingDown else { return }
                self.countdownRemaining = remaining
                self.countdownWindow.show(remaining: remaining, on: display)
                try? await Task.sleep(for: .seconds(1))
            }
            guard let self, token == self.countdownToken, self.phase == .countingDown else { return }
            // Gone before the recorder starts, whatever else is left out of it.
            self.releaseCountdown()
            try? await Task.sleep(for: .seconds(RecordingCountdown.settleSeconds))
            guard token == self.countdownToken, self.phase == .countingDown else { return }
            self.countdownToken += 1
            self.pickerMeetingID = nil
            _ = self.phase.handle(.countdownFinished)
            self.startRecording(choice)
        }
    }

    /// The countdown was given up, or it is over: no window, no task, and Escape is the app's in front again.
    private func endCountdown() {
        countdownToken += 1
        countdownTask?.cancel()
        countdownTask = nil
        pickerMeetingID = nil
        releaseCountdown()
    }

    private func releaseCountdown() {
        countdownWindow.close()
        countdownRemaining = nil
        holdsEscapeForCountdown?(false)
    }

    private func startRecording(_ choice: CaptureChoice) {
        let startedAt = Date()
        let placement = ScreenRecordingPlacement.decide(
            meeting: meetingLink.liveMeeting(),
            recordingsFolder: recordingsFolder,
            revealsInFinder: settings.screenRecordingRevealsInFinder
        )
        let options = settings.screenRecordingPreferences.options(
            capturesMicrophone: choice.capturesMicrophone, capturesSystemAudio: choice.capturesSystemAudio
        )
        let destination = ScreenRecorders.destination(in: placement.folder, startedAt: startedAt, name: choice.name)
        guard let recorder = makeRecorder(choice.target, options, destination) else {
            failedToStart(ScreenRecordingProblem(failure: .captureFailed("This Mac cannot record the screen.")))
            return
        }
        let run = Run(recorder: recorder, placement: placement, subject: choice.name, requestedAt: startedAt)
        self.run = run
        subject = choice.name
        belongsToMeeting = placement.belongsToMeeting
        self.startedAt = nil
        problem = nil
        // The last result is about the one before: this one has its own.
        lastOutcome = nil
        // Set before the call: a recording can end the moment it starts, and its report must find a handler.
        recorder.onEnded = { [weak self, weak run] result in
            guard let self, let run else { return }
            self.conclude(run, with: result)
        }
        // Before the file is made: a recording that ended while paused no longer has a pause to resume.
        recorder.onEnding = { [weak self, weak run] in
            guard let self, let run, self.run === run, !run.isConcluded else { return }
            _ = self.phase.handle(.endingByItself)
        }
        Task { await launch(run) }
    }

    private func launch(_ run: Run) async {
        // Recovery may be finishing an old file in the same folder meanwhile: it leaves the file
        // this recording holds alone, so a start does not wait for it.
        guard !run.isConcluded, !run.stopWasRequested else { return }

        // The folder of a recording on its own is made by the recorder, which also picks a name that
        // is free; a meeting's is made by the meeting's store, which keeps it private. Both run off
        // the main thread: the disk may be slow, or on the network.
        if let meeting = run.placement.meeting {
            let store = meetingLink.store()
            let isReady = await Task.detached(priority: .userInitiated) {
                guard let store else { return false }
                return (try? store.prepareRecordingsDirectory(of: meeting.folder)) != nil
            }.value
            guard !run.isConcluded, !run.stopWasRequested else { return }
            guard isReady else {
                Log.recording.error("the meeting's folder could not be prepared for a recording")
                abandonStart(of: run, showing: .meetingFolderUnusable)
                return
            }
        }

        let failure: ScreenRecordingFailure?
        do {
            try await run.recorder.start()
            failure = nil
        } catch {
            failure = error
        }
        // Stopped or ended meanwhile: whoever ended it reports the result, and a failed start that
        // was cancelled is not a problem to show.
        guard !run.isConcluded, !run.stopWasRequested else { return }

        if let failure {
            Log.recording.error("a recording could not start")
            // A stop that arrived while it started: the person who asked did not want a recording,
            // so there is nothing to say.
            let problem = failure == .cancelled
                ? nil : ScreenRecordingProblem(failure: failure, savedWithMeeting: run.placement.belongsToMeeting)
            abandonStart(of: run, showing: problem)
            return
        }
        run.startedAt = run.recorder.startedAt ?? Date()
        startedAt = run.startedAt
        // A pause asked for while it started was kept by the recorder: it begins paused, and so does the phase.
        _ = phase.handle(run.wantsPaused ? .startSucceededPaused : .startSucceeded)
        // The recorder keeps a pause asked for while it starts, but not one asked for before it had begun
        // to (a meeting's folder was still being made): saying it again changes nothing when it has it.
        if run.wantsPaused { await run.recorder.pause() }
    }

    /// A start that did not come to be: nothing records and no file is kept.
    private func abandonStart(of run: Run, showing problem: ScreenRecordingProblem?) {
        run.isConcluded = true
        self.run = nil
        subject = ""
        belongsToMeeting = false
        _ = phase.handle(.startFailed)
        if let problem { report(problem) }
        run.release()
    }

    private func failedToStart(_ problem: ScreenRecordingProblem) {
        _ = phase.handle(.startFailed)
        subject = ""
        belongsToMeeting = false
        report(problem)
    }

    /// Shows what is in the way, where the person will see it: on the Meetings tab, in the popover.
    private func report(_ problem: ScreenRecordingProblem) {
        self.problem = problem
        showMeetingsTab?()
    }

    // MARK: Stopping

    /// - Parameter forSleep: The Mac is going to sleep: if this is what stops the recording, it is
    ///   reported as one the person did not stop. A stop already under way is not renamed.
    private func beginStopping(_ run: Run, forSleep: Bool = false) {
        guard run.finishTask == nil, !run.isConcluded else { return }
        run.stopWasRequested = true
        run.endedForSleep = forSleep
        // A start given up is told apart from a recording stopped: when nothing was made, nothing is said.
        run.cancelledDuringStart = phase == .starting
        // Stopped from outside (the meeting ended, the Mac is going to sleep): the icon and the
        // strip say the file is being finished, as they do for a Stop that was pressed. Paused or not.
        if phase.isRunning { _ = phase.handle(.stopRequested) }
        run.finishTask = Task { [weak self] in
            let result = await run.recorder.stop()
            self?.conclude(run, with: result)
        }
    }

    /// The recording is over, however it ended. Whichever of the stop and the recorder's own report
    /// arrives first is acted on, and the second changes nothing.
    private func conclude(_ run: Run, with result: ScreenRecordingResult) {
        guard !run.isConcluded else { return }
        run.isConcluded = true
        // `stoppedByPerson` is what `stop()` says; anything else ended without being asked to, even
        // when a stop raced with it and returned its result. The sleep is the one stop that was not
        // the person's, and the recorder cannot tell.
        let outcome = ScreenRecordingOutcome(
            result: result,
            subject: run.subject,
            endedByItself: result.reason != .stoppedByPerson,
            endedForSleep: run.endedForSleep,
            cancelledDuringStart: run.cancelledDuringStart
        )
        let startedAt = run.startedAt ?? run.requestedAt

        // Where the video begins on the meeting's transcript: the meeting's clock when it was asked
        // for (captured then, in the placement), plus the time the start took.
        let offset = run.placement.meeting?.meetingTime.map {
            ScreenRecordingOffset.seconds(meetingTimeAtRequest: $0, requestedAt: run.requestedAt, firstFrameAt: startedAt)
        }
        if let meeting = run.placement.meeting,
           let entry = outcome.meetingEntry(startedAt: startedAt, in: meeting.folder, offsetSeconds: offset) {
            if !meetingLink.attach(entry, meeting.id) {
                // The meeting was saved before this finished (its Stop waits only so long for the file):
                // the entry goes into the saved document, which is how the video gets its play controls,
                // its transcript lines and its notes.
                if meetingLink.attachToSaved(entry, meeting.folder) {
                    Log.recording.info("a recording ended after its meeting was saved: it was added to the saved meeting")
                } else {
                    Log.recording.error("a recording ended after its meeting was saved and could not be added to it: it is listed from the meeting's folder")
                }
            }
        }
        // A start the person gave up leaves nothing to show.
        lastOutcome = outcome.isCancelledBeforeStarting ? nil : outcome
        if let file = outcome.file {
            rememberNote(outcome.rowNote, for: file)
            if run.placement.meeting == nil, run.placement.revealsWhenDone, !outcome.endedByItself { revealInFinder(file) }
            if isShowingList { refreshList() }
        }
        if let message = outcome.notification { notify?(message.title, message.body) }
        if run.endedForSleep, outcome.file != nil { meetingLink.endedForSleep() }

        if self.run === run {
            self.run = nil
            subject = ""
            self.startedAt = nil
            belongsToMeeting = false
            _ = phase.handle(phase == .finishing || phase == .starting ? .finished : .endedByItself)
        }
        run.release()
    }

    // MARK: The meeting, the Mac and the app

    /// The meeting is about to stop. A recording that belongs to it is asked to stop first, and the
    /// meeting waits for it to be recorded in its document, but only for `limit`: the meeting's Stop
    /// is the person's, and the capture of the meeting does not go on for as long as a file takes. A
    /// recording that is not finished by then is found in the meeting's folder when it is.
    func finishRecording(belongingTo meetingID: UUID, within limit: Duration = ScreenRecordingLimits.meetingStopWait) async {
        // The picker said "saved with the meeting in progress"; there will not be one. The meeting
        // no longer says it is being recorded, so it is the picker that remembers which one it meant.
        if phase.isWaitingToStart, pickerMeetingID == meetingID { cancelChoosing() }
        guard let run, run.placement.meeting?.id == meetingID else { return }
        beginStopping(run)
        await waitForEnd(of: run, within: limit)
    }

    /// The Mac is going to sleep: stop and save. Nothing restarts on wake.
    func stopForSleep() {
        cancelChoosing()
        guard let run, !run.isConcluded else { return }
        beginStopping(run, forSleep: true)
    }

    /// The app is quitting: finish the file, and give up waiting after `limit`. A file that is not
    /// finished by then is finished at the next launch.
    func finishBeforeQuitting(within limit: Duration = .seconds(8)) async {
        cancelChoosing()
        guard let run, !run.isConcluded else { return }
        beginStopping(run)
        await waitForEnd(of: run, within: limit)
    }

    /// Returns when the recording has been concluded, or after `limit`: the recording goes on being
    /// finished, and whoever waited has stopped waiting.
    private func waitForEnd(of run: Run, within limit: Duration) async {
        _ = await TimeLimit.run(within: limit) { await run.concluded(); return true }
    }

    /// Gives up what has not started: the picker, or the countdown.
    private func cancelChoosing() {
        guard phase.isWaitingToStart else { return }
        for effect in phase.handle(.toggleRequested) { perform(effect) }
    }

    /// Whether quitting has a recording to finish.
    var holdsAFile: Bool { phase.holdsAFile }

    // MARK: Launch

    /// Finishes the partial recordings a crash left behind: in the recordings folder and in the
    /// folders of meetings. Done once, when the app starts, off the main thread, and nothing asks
    /// for a permission. A recording that starts meanwhile waits for it.
    func recoverAtLaunch() {
        guard isAvailable, recoveryTask == nil else { return }
        let recordings = recordingsFolder
        let meetings = meetingLink.meetingsRoot()
        recoveryTask = Task { [weak self] in
            let folders = await Task.detached(priority: .utility) {
                ScreenRecordingLibrary.foldersNeedingRecovery(recordingsFolder: recordings, meetingsRoot: meetings)
            }.value
            var total = RecoveryReport()
            for folder in folders {
                let report = await ScreenRecorders.recoverUnfinished(in: folder)
                total.recovered += report.recovered
                total.skipped += report.skipped
                total.failed += report.failed
            }
            // Only what was really finished is said to the person. A file that was left alone on
            // purpose is not theirs to hear about, and one of theirs that could not be finished
            // would be heard about at every launch: both go to the log, as counts.
            if total.skipped > 0 || total.failed > 0 {
                Log.recording.info("recovery left \(total.skipped, privacy: .public) file(s) alone and could not finish \(total.failed, privacy: .public)")
            }
            let recovered = total.recovered.count
            guard recovered > 0 else { return }
            Log.recording.info("finished \(recovered, privacy: .public) recording(s) the last run left unfinished")
            guard let self else { return }
            // The list lives in the Meetings tab: with the tab off, the notice points at the folder.
            notify?(
                "Screen recording saved",
                ScreenRecordingLabels.recoveryNotice(recovered: recovered, listIsReachable: settings.isEnabled(.meetings))
            )
        }
    }

    // MARK: Notes

    private func rememberNote(_ note: String?, for file: URL) {
        guard let note else { return }
        if isShowingList {
            rowNotes[file.standardizedFileURL.path] = note
        } else {
            pendingRowNotes[file.standardizedFileURL.path] = note
        }
    }

    // MARK: Preview

    /// Fills the model with sample content, without recording anything. Used only by the snapshot
    /// renderer.
    func applyPreview(
        phase: ScreenRecordingPhase,
        subject: String = "",
        elapsed: TimeInterval = 0,
        belongsToMeeting: Bool = false,
        problem: ScreenRecordingProblem? = nil,
        outcome: ScreenRecordingOutcome? = nil,
        finishingProgress: Double? = nil,
        countdownRemaining: Int? = nil
    ) {
        self.phase = phase
        self.countdownRemaining = countdownRemaining
        previewProgress = finishingProgress
        self.subject = subject
        previewElapsed = phase == .idle ? nil : elapsed
        self.belongsToMeeting = belongsToMeeting
        self.problem = problem
        lastOutcome = outcome
        isShowingList = false
    }

    /// Shows `items` as the list, with `notes` on their rows. Used only by the snapshot renderer.
    func applyPreviewList(_ items: [ScreenRecordingItem], durations: [String: TimeInterval], notes: [String: String]) {
        self.items = items
        self.durations = durations
        rowNotes = notes
        isShowingList = true
        isLoadingItems = false
    }

    func applyPreviewClosedList() {
        isShowingList = false
    }
}

// MARK: - The list of recordings

extension ScreenRecordingViewModel {
    /// Opens the Screen recordings screen of the Meetings tab, and reads the folders.
    func showList() {
        // What the rows say about how a recording ended is shown for this opening, and gone the
        // next time: the person has read it, or chose not to.
        rowNotes = pendingRowNotes
        pendingRowNotes = [:]
        // The rows say it now: the card on the tab's home would repeat it.
        lastOutcome = nil
        isShowingList = true
        refreshList()
    }

    func hideList() {
        isShowingList = false
    }

    /// Escape: back from the list. False when it is not open, so the popover closes.
    func stepBack() -> Bool {
        guard isShowingList else { return false }
        isShowingList = false
        return true
    }

    /// Reads the folders again, off the main thread. Done when the screen opens and when a
    /// recording ends while it is open; nothing watches the folders. A read asked for while one
    /// runs is done once more when it ends, so the list is never older than the last request.
    func refreshList() {
        guard listTask == nil else {
            listIsStale = true
            return
        }
        isLoadingItems = true
        let recordings = recordingsFolder
        let meetings = meetingLink.meetingsRoot()
        listTask = Task { [weak self] in
            var found: [ScreenRecordingItem] = []
            repeat {
                self?.listIsStale = false
                found = await Task.detached(priority: .utility) {
                    ScreenRecordingLibrary.load(recordingsFolder: recordings, meetingsRoot: meetings)
                }.value
            } while self?.listIsStale == true
            guard let self else { return }
            items = found
            isLoadingItems = false
            listTask = nil
        }
    }

    // MARK: Rows

    /// The length of a recording: what its meeting recorded, else what was read from the file.
    func duration(of item: ScreenRecordingItem) -> TimeInterval? {
        item.duration ?? durations[item.id]
    }

    /// Reads the length of a recording from its file. Asked for by the rows that are on screen, so a
    /// long list is not read in full, and kept for the rest of the run.
    func loadDuration(of item: ScreenRecordingItem) async {
        guard item.duration == nil, !item.isMissing, durations[item.id] == nil else { return }
        let seconds = await ScreenRecordingFiles.duration(of: item.file)
        if let seconds { durations[item.id] = seconds }
    }

    /// Whether a row's file is still a recording it is safe to act on. The row is as old as the last
    /// read of the folder, and a meeting's document can name any path: Open, Copy and Delete only ever
    /// act on a finished recording that is a regular file and not a link.
    private func canAct(on item: ScreenRecordingItem) -> Bool {
        !item.isMissing && ScreenRecordingLibrary.isRecordingFile(item.file)
    }

    func open(_ item: ScreenRecordingItem) {
        guard canAct(on: item) else { return }
        NSWorkspace.shared.open(item.file)
    }

    /// Plays the recording a transcript line falls in, in TaskBar's own player, at that moment and
    /// under that line. A file that is gone, or that is not a recording, is said so and nothing opens.
    func play(_ moment: TranscriptVideoMoment, among items: [ScreenRecordingItem], line: String) {
        guard let item = items.first(where: { $0.id == moment.recordingID }), canAct(on: item) else {
            appState.showToast(RecordingPlayerRules.fileMissing)
            return
        }
        player.onFailure = { [weak self] in self?.appState.showToast(RecordingPlayerRules.cannotPlay) }
        // A video played aloud while a meeting records would be heard by it: it opens paused, and says so.
        player.open(
            file: item.file, at: moment.seconds, title: RecordingPlayerRules.title(forLine: line),
            plays: RecordingPlayerRules.startsPlaying(whileMeeting: meetingLink.meetingPhase())
        )
    }

    func reveal(_ item: ScreenRecordingItem) {
        guard canAct(on: item) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.file])
    }

    /// Puts the file itself on the pasteboard, so it can be pasted into a chat or a mail.
    func copy(_ item: ScreenRecordingItem) {
        guard canAct(on: item) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item.file as NSURL])
        appState.showToast("Recording copied")
    }

    /// Moves the file to the Trash, and forgets it in the meeting that held it.
    func delete(_ item: ScreenRecordingItem) {
        // A file that is gone is only forgotten; anything that is not a recording is left alone.
        guard item.isMissing || canAct(on: item) else { return }
        do {
            if !item.isMissing { try FileManager.default.trashItem(at: item.file, resultingItemURL: nil) }
        } catch {
            appState.showToast("Could not move the recording to the Trash")
            return
        }
        if let owner = item.owner { meetingLink.forget(item.file, owner.folderName) }
        items.removeAll { $0.id == item.id }
        appState.showToast("Moved to the Trash")
    }

    /// Opens the meeting a recording belongs to.
    func openMeeting(of item: ScreenRecordingItem) {
        guard let owner = item.owner else { return }
        isShowingList = false
        meetingLink.openMeeting(owner.folderName)
    }
}

// MARK: - One recording

extension ScreenRecordingViewModel {
    /// A recording from the choice to the file. A class, so the recorder's own report and a stop
    /// that raced with it can both find it, and the first to conclude it wins.
    @MainActor
    fileprivate final class Run {
        let recorder: any ScreenRecording
        let placement: ScreenRecordingPlacement
        let subject: String
        /// When the person chose, for the file's name and as the start if capture never reported one.
        let requestedAt: Date
        var startedAt: Date?
        var isConcluded = false
        var stopWasRequested = false
        /// The Mac was going to sleep when it was stopped.
        var endedForSleep = false
        /// It was still starting when it was stopped.
        var cancelledDuringStart = false
        var finishTask: Task<Void, Never>?
        /// What the person last asked of the pause, and the task that is carrying it to the recorder.
        var wantsPaused = false
        var pauseWorker: Task<Void, Never>?
        private var waiters: [CheckedContinuation<Void, Never>] = []

        init(recorder: any ScreenRecording, placement: ScreenRecordingPlacement, subject: String, requestedAt: Date) {
            self.recorder = recorder
            self.placement = placement
            self.subject = subject
            self.requestedAt = requestedAt
        }

        private var isReleased = false

        /// Returns when the recording has been concluded and everything that follows from it is done.
        func concluded() async {
            if isReleased { return }
            await withCheckedContinuation { waiters.append($0) }
        }

        /// Lets everyone who is waiting for the end go on.
        func release() {
            isReleased = true
            let pending = waiters
            waiters = []
            for waiter in pending { waiter.resume() }
        }
    }
}
