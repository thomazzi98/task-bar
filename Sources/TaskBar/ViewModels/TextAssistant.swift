import Foundation
import Observation
import TaskBarCore

/// Voice dictation and "Tidy up" for whichever text editor is active.
///
/// Editors identify themselves with a `targetID`, so one assistant serves every notes field and
/// every text field that offers dictation, while guaranteeing that only one dictation or rewrite
/// runs at a time.
@MainActor
@Observable
final class TextAssistant {
    enum DictationState: Equatable {
        case idle
        /// Asking for permission or loading the speech model.
        case preparing(String)
        case listening
    }

    /// A rewrite waiting for the user to accept or discard it.
    struct Proposal: Equatable {
        var targetID: String
        var original: String
        var rewritten: String
        var style: PolishStyle
        var engineName: String
    }

    /// A text field that offers dictation and has the keyboard.
    struct FocusedField {
        var targetID: String
        var toggleDictation: @MainActor () -> Void
    }

    /// What `preparing` says before there is anything more specific to say. A field shows no line
    /// for these two, only for the longer waits (a speech model being downloaded).
    static let defaultPreparingStatus = "Preparing…"
    static let finishingStatus = "Finishing…"

    private(set) var dictationState: DictationState = .idle
    private(set) var dictationTargetID: String?
    private(set) var polishingTargetID: String?
    /// The field whose dictation Whisper is rewriting, for a moment after the person stopped.
    private(set) var improvingTargetID: String?
    private(set) var proposal: Proposal?
    private(set) var errorMessage: String?
    private(set) var errorTargetID: String?
    /// The last accepted rewrite of each editor: the text before it and the text it wrote, for one-step
    /// revert while the editor still holds what the rewrite wrote.
    private(set) var appliedRewrites: [String: RewriteRules.Applied] = [:]
    /// Snapshots only: draws every field's buttons as if the pointer were over it.
    var showsFieldControlsAlways = false

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let appState: AppState
    @ObservationIgnored private var engine: (any DictationEngine)?
    /// Whether `engine` has finished starting. Until it has there is nothing to flush, and whoever is
    /// starting it stops it when it returns and finds it was let go of: an engine is asked to stop
    /// once, and never while it is still starting.
    @ObservationIgnored private var engineIsStarted = false
    /// A dictation in another field, asked for while this one was delivering its last words. It starts
    /// when they are in.
    @ObservationIgnored private var queuedStart: (@MainActor () -> Void)?
    /// The field `queuedStart` is for, so that it shows as dictating and a second click cancels it.
    private(set) var queuedTargetID: String?
    @ObservationIgnored private var polishTask: Task<Void, Never>?
    @ObservationIgnored private var dictationWriter: ((String) -> Void)?
    @ObservationIgnored private var dictationPlaceCaret: ((Int) -> Void)?
    @ObservationIgnored private var dictationHead = ""
    @ObservationIgnored private var dictationTail = ""
    @ObservationIgnored private var dictationIsSingleLine = false
    @ObservationIgnored private var stopTask: Task<Void, Never>?
    /// The dictation whose recogniser is being stopped, while its last words are awaited.
    @ObservationIgnored private var stoppingGeneration: Int?
    /// What the second recogniser needs to rewrite the dictation that is running, once it has stopped.
    /// Nil for a field that cannot be read back, whose dictation is left as Apple wrote it.
    @ObservationIgnored private var dictationContext: DictationContext?
    @ObservationIgnored private var improveTask: Task<Void, Never>?
    /// Counts the dictations begun, so that one that was stopped can tell whether another began since.
    @ObservationIgnored private var dictationGeneration = 0
    /// Where Whisper comes from, when the person turned it on. Set by the app; nil leaves dictation
    /// as it was.
    @ObservationIgnored var speechRefinement: SpeechRefinementModel?
    /// The text field that has the keyboard, when it offers dictation. ⌘D starts or stops it.
    @ObservationIgnored private(set) var focusedField: FocusedField?
    /// What the meeting is doing and whether it listens to the person: the microphone of a field is
    /// also the meeting's. Set by the app, which owns the meeting; idle until then.
    @ObservationIgnored var meetingState: () -> (phase: MeetingPhase, hearsMe: Bool) = { (.idle, false) }
    /// The engine a dictation uses. The developer command that drives the fields replaces it with a
    /// scripted one, so what happens to a field can be checked without a voice.
    @ObservationIgnored var makeEngine: @MainActor () -> any DictationEngine = { Dictation.makeEngine() }
    /// Asks for the microphone, and for speech recognition where the system wants it. The developer
    /// command that drives the fields replaces it, since a check has nobody to answer a prompt.
    @ObservationIgnored var requestPermissions: @MainActor () async -> DictationError? = {
        guard await DictationPermissions.requestMicrophone() else { return .microphoneDenied }
        if #unavailable(macOS 26.0) {
            guard await DictationPermissions.requestSpeechRecognition() else { return .speechRecognitionDenied }
        }
        return nil
    }

    init(settings: SettingsStore, appState: AppState) {
        self.settings = settings
        self.appState = appState
    }

    // MARK: Queries

    func isDictating(_ targetID: String) -> Bool {
        (dictationTargetID == targetID && dictationState != .idle) || queuedTargetID == targetID
    }

    func isPolishing(_ targetID: String) -> Bool {
        polishingTargetID == targetID
    }

    func isImproving(_ targetID: String) -> Bool {
        improvingTargetID == targetID
    }

    func proposal(for targetID: String) -> Proposal? {
        proposal?.targetID == targetID ? proposal : nil
    }

    func error(for targetID: String) -> String? {
        errorTargetID == targetID ? errorMessage : nil
    }

    /// Whether a rewrite of this editor can be undone: only while it still holds what the rewrite
    /// wrote, since putting the old text back would erase what was typed after.
    func canRevert(_ targetID: String, currentText: String) -> Bool {
        RewriteRules.canRevert(appliedRewrites[targetID], current: currentText)
    }

    /// Whether a rewrite is being written, in any editor. The rewrite is one at a time, app-wide.
    var isTidyingUp: Bool { polishingTargetID != nil }

    /// What a field's microphone button says: the language, and while a meeting records, that the
    /// meeting hears it too.
    func microphoneHelp(for targetID: String) -> String {
        let language = Dictation.label(for: settings.dictationLocale.identifier(.bcp47))
        let meeting = meetingState()
        return DictationHelp.microphone(
            language: language, isDictating: isDictating(targetID), meeting: meeting.phase, meetingHearsMe: meeting.hearsMe
        )
    }

    /// What a field being dictated into says about the meeting, when the meeting hears the dictation:
    /// the shortcut that starts it has no tooltip to say so.
    func meetingNotice() -> String? {
        let meeting = meetingState()
        return DictationHelp.meetingNotice(meeting: meeting.phase, meetingHearsMe: meeting.hearsMe)
    }

    /// The engine "Tidy up" would use right now, or why none is available.
    var polisherResolution: PolisherProvider.Resolution {
        resolvePolisher?() ?? PolisherProvider.resolve(preference: settings.polisherPreference)
    }

    /// The developer command that drives the fields gives "Tidy up" a scripted model, so what a
    /// rewrite does to a field can be checked without one installed.
    @ObservationIgnored var resolvePolisher: (() -> PolisherProvider.Resolution)?

    // MARK: Dictation

    /// Starts dictating into `text` at `insertionOffset` (a UTF-16 offset; `nil` appends), or
    /// stops when this editor is already dictating. `write` receives the updated text. A field of
    /// one line passes `singleLine`, so nothing dictated ever breaks it, and `placeCaret` to be
    /// told where the caret belongs after each write. `read` gives what the field holds now: with it,
    /// and with Whisper on, the words are rewritten a moment after the person stops, unless they have
    /// touched the field by then. Without it they stay as Apple wrote them.
    ///
    /// Asked for while another field is dictating, it waits for that field's last words to be in the
    /// text and then starts: they are the person's, and a recogniser that is stopped delivers them a
    /// moment later.
    func toggleDictation(
        targetID: String,
        text: String,
        insertionOffset: Int?,
        singleLine: Bool = false,
        placeCaret: ((Int) -> Void)? = nil,
        read: (() -> String)? = nil,
        write: @escaping (String) -> Void
    ) {
        if queuedTargetID == targetID {
            // Asked for twice: the second click takes it back.
            dropQueuedStart()
            return
        }
        if dictationState != .idle {
            let wasThisTarget = dictationTargetID == targetID
            endDictation()
            if wasThisTarget { return }
            if dictationState != .idle {
                queuedTargetID = targetID
                queuedStart = { [self] in
                    startDictation(
                        targetID: targetID, text: text, insertionOffset: insertionOffset, singleLine: singleLine,
                        placeCaret: placeCaret, read: read, write: write
                    )
                }
                return
            }
        }
        dropQueuedStart()
        startDictation(
            targetID: targetID, text: text, insertionOffset: insertionOffset, singleLine: singleLine,
            placeCaret: placeCaret, read: read, write: write
        )
    }

    private func startDictation(
        targetID: String,
        text: String,
        insertionOffset: Int?,
        singleLine: Bool,
        placeCaret: ((Int) -> Void)?,
        read: (() -> String)?,
        write: @escaping (String) -> Void
    ) {
        clearError()
        // A dictation that starts is the person's latest: what is still being improved no longer is.
        cancelImproving()
        dictationGeneration += 1
        let generation = dictationGeneration

        let (head, tail) = DictationText.split(text, atUTF16Offset: insertionOffset)
        dictationHead = head
        dictationTail = tail
        dictationIsSingleLine = singleLine
        dictationPlaceCaret = placeCaret
        dictationWriter = write
        dictationContext = read.map {
            DictationContext(head: head, tail: tail, singleLine: singleLine, write: write, placeCaret: placeCaret, read: $0)
        }
        dictationTargetID = targetID
        dictationState = .preparing(Self.defaultPreparingStatus)

        Task { await beginDictation(targetID: targetID, generation: generation) }
    }

    /// Ends the dictation that is running, and whatever is waiting to start after it. A stop that has
    /// begun is not begun again, so a second Escape or click while the last words are being delivered
    /// does nothing.
    func stopDictation() {
        dropQueuedStart()
        endDictation()
    }

    private func dropQueuedStart() {
        queuedStart = nil
        queuedTargetID = nil
    }

    /// Stops the running dictation, and waits for the last words when there is a recogniser to ask.
    private func endDictation() {
        guard dictationState != .idle, stoppingGeneration != dictationGeneration else { return }
        guard let engine, engineIsStarted else {
            // Still asking for permission or starting the recogniser: nothing to flush. A start under
            // way stops its own engine when it returns and finds it was let go of.
            self.engine = nil
            finishDictation()
            return
        }
        self.engine = nil
        let targetID = dictationTargetID
        // Taken now: a dictation that starts at once has a context of its own.
        let context = dictationContext
        let generation = dictationGeneration
        stoppingGeneration = generation
        dictationState = .preparing(Self.finishingStatus)
        stopTask = Task { [weak self] in
            // The recogniser revises its last words when the audio ends; wait for them so the
            // final text is what stays in the note.
            await engine.stop()
            guard let self else { return }
            if self.stoppingGeneration == generation {
                self.stoppingGeneration = nil
                self.stopTask = nil
            }
            // The engine ends the dictation itself when its results run out, so by now it may be over
            // already. What matters is that no other dictation has begun since this one was stopped.
            if self.dictationGeneration == generation {
                if let context, let targetID {
                    self.improve(context, speech: engine.keptSpeech(), targetID: targetID)
                }
                if self.dictationState != .idle { self.finishDictation() }
            }
            self.startQueued()
        }
    }

    private func startQueued() {
        guard let start = queuedStart, dictationState == .idle else { return }
        dropQueuedStart()
        start()
    }

    /// Stops a dictation into one of a window's fields (ids that start with `prefix`) when the window
    /// goes away without its views being taken apart, as the meeting panel does.
    func stopDictation(inFieldsStartingWith prefix: String) {
        if queuedTargetID?.hasPrefix(prefix) == true { dropQueuedStart() }
        guard dictationTargetID?.hasPrefix(prefix) == true else { return }
        endDictation()
    }

    /// Stops and returns once the last words are in the text, for a field that is about to use it:
    /// Return in a field that sends what it holds.
    func stopDictationAndWait() async {
        guard dictationState != .idle else { return }
        stopDictation()
        await stopTask?.value
    }

    /// Does `action` once any dictation is over and its last words are in: the Start button of a
    /// meeting whose title or context is being dictated, a button that sends a field. With no dictation
    /// running it does it at once.
    func afterDictation(_ action: @escaping @MainActor () -> Void) {
        guard dictationState != .idle else { return action() }
        Task {
            await stopDictationAndWait()
            action()
        }
    }

    /// The person typed in the field while it was being dictated into. What they typed stays, and
    /// nothing more is written over it, whichever words the recogniser still has to deliver.
    func detachDictation(from targetID: String) {
        if queuedTargetID == targetID { dropQueuedStart() }
        guard dictationTargetID == targetID else { return }
        dictationWriter = nil
        // What was typed is theirs: the words are not rewritten under them.
        dictationContext = nil
        endDictation()
    }

    private func beginDictation(targetID: String, generation: Int) async {
        // Whether this dictation is still the one running. It is not once it was stopped, or another
        // began, while one of the waits below was going on: what it finds then belongs to the other.
        func isCurrent() -> Bool { isRunning(generation) }

        guard AppBundle.isBundled else {
            return failDictation(DictationError.needsBundledApp.localizedDescription, targetID: targetID, generation: generation)
        }

        // System permission dialogs take focus away; keep the popover from closing meanwhile.
        let permission = await appState.holdingOpen { await requestPermissions() }
        guard generation == dictationGeneration else { return }
        if let permission {
            return failDictation(permission.localizedDescription, targetID: targetID, generation: generation)
        }
        // The user may have cancelled while a permission prompt was up.
        guard isCurrent() else { return }

        let engine = makeEngine()
        self.engine = engine
        engineIsStarted = false
        // With Whisper on, the audio is kept in memory and the server gets ready while the person speaks.
        if dictationContext != nil, let files = speechRefinement?.dictationFiles() {
            engine.keepSpeech()
            speechRefinement?.dictationBegan(with: files)
        }
        do {
            try await engine.start(
                locale: settings.dictationLocale,
                onStatus: { [weak self] status in
                    guard let self, self.isRunning(generation) else { return }
                    self.dictationState = .preparing(status)
                },
                onUpdate: { [weak self] transcript in
                    self?.applyTranscript(transcript, generation: generation)
                },
                onFinish: { [weak self, weak engine] failure in
                    guard let self, let engine else { return }
                    self.engineEnded(engine, failure: failure, targetID: targetID, generation: generation)
                }
            )
            guard generation == dictationGeneration, self.engine === engine else {
                // Stopped, or replaced by another dictation, while it was starting: it is running by
                // now, and nothing else will stop it.
                await engine.stop()
                return
            }
            engineIsStarted = true
            dictationState = .listening
            Log.voice.info("dictation started (\(self.settings.dictationLocale.identifier(.bcp47), privacy: .public))")
        } catch {
            guard generation == dictationGeneration, self.engine === engine else {
                // Another dictation is running: this one's failure is not its to report or to end.
                await engine.stop()
                return
            }
            self.engine = nil
            failDictation(error.localizedDescription, targetID: targetID, generation: generation)
        }
    }

    /// Whether the dictation begun as `generation` is the one running now.
    private func isRunning(_ generation: Int) -> Bool {
        generation == dictationGeneration && dictationState != .idle
    }

    private func applyTranscript(_ transcript: DictationTranscript, generation: Int) {
        guard isRunning(generation) else { return }
        dictationContext?.words = transcript.text
        let composition = DictationText.compose(
            head: dictationHead, spoken: transcript.text, tail: dictationTail, singleLine: dictationIsSingleLine
        )
        dictationWriter?(composition.text)
        dictationPlaceCaret?(composition.caretOffset)
    }

    /// The recogniser has nothing more to say: its results ran out, after it was stopped or by
    /// themselves. A recogniser that ended on its own still has the microphone open until it is
    /// asked to stop.
    private func engineEnded(_ engine: any DictationEngine, failure: String?, targetID: String, generation: Int) {
        guard isRunning(generation) else { return }
        if let failure { setError(failure, targetID: targetID) }
        if self.engine === engine {
            self.engine = nil
            // One that is still starting is stopped by the start, when it returns.
            if engineIsStarted { Task { await engine.stop() } }
        }
        finishDictation()
    }

    private func failDictation(_ message: String, targetID: String, generation: Int) {
        // A failure that comes after another dictation began is not that one's.
        guard generation == dictationGeneration else { return }
        Log.voice.error("dictation failed: \(message, privacy: .public)")
        setError(message, targetID: targetID)
        finishDictation()
    }

    private func finishDictation() {
        // Every way a dictation ends comes through here, and a server warmed for one that sent
        // nothing (empty, typed over, failed to start) would otherwise run until the app quits.
        speechRefinement?.dictationEnded()
        dictationState = .idle
        dictationTargetID = nil
        dictationWriter = nil
        dictationPlaceCaret = nil
        dictationContext = nil
        dictationHead = ""
        dictationTail = ""
    }

    // MARK: Improving dictation with Whisper

    /// Everything it takes to rewrite one dictation once it has stopped, apart from the dictation
    /// state, which belongs to whichever dictation is running.
    private final class DictationContext {
        let head: String
        let tail: String
        let singleLine: Bool
        let write: (String) -> Void
        let placeCaret: ((Int) -> Void)?
        let read: () -> String
        /// The words the recogniser wrote last.
        var words = ""

        init(
            head: String, tail: String, singleLine: Bool,
            write: @escaping (String) -> Void, placeCaret: ((Int) -> Void)?, read: @escaping () -> String
        ) {
            self.head = head
            self.tail = tail
            self.singleLine = singleLine
            self.write = write
            self.placeCaret = placeCaret
            self.read = read
        }
    }

    /// Sends what was dictated to Whisper and, when its words are the same speech better written,
    /// puts them in place of Apple's, unless the person has touched the field meanwhile. Whatever goes
    /// wrong (no answer, a guard, a field that changed) leaves Apple's words, and says nothing.
    private func improve(_ context: DictationContext, speech: [Int16], targetID: String) {
        guard let files = speechRefinement?.dictationFiles(), let service = speechRefinement?.service else { return }
        let seconds = Double(speech.count) / Double(PCM16.sampleRate)
        let live = context.words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !live.isEmpty, seconds >= DictationRefinement.minimumSeconds else { return }

        let code = settings.dictationLocale.language.languageCode?.identifier
        let prompt = code == "pt" ? WhisperPrompt.make(glossary: "", language: .portugueseBrazil) : nil
        improvingTargetID = targetID
        improveTask = Task { [weak self] in
            var text: String?
            do {
                text = try await service.transcribeDictation(
                    pieces: DictationRefinement.pieces(of: speech), language: code ?? "auto", prompt: prompt,
                    server: files.server, model: files.model
                )
            } catch {
                Log.voice.error("improving a dictation failed: \(Log.describe(error), privacy: .public)")
            }
            guard let self, !Task.isCancelled, self.improvingTargetID == targetID else { return }
            self.improvingTargetID = nil
            guard let text, case .use(let better) = RefinementGuard.judge(live: live, whisper: text, audioSeconds: seconds),
                  let composed = DictationRefinement.replacing(
                      live: live, with: better, head: context.head, tail: context.tail,
                      singleLine: context.singleLine, in: context.read()
                  )
            else { return }
            context.write(composed.text)
            context.placeCaret?(composed.caretOffset)
        }
    }

    private func cancelImproving() {
        improveTask?.cancel()
        improveTask = nil
        improvingTargetID = nil
    }

    // MARK: Text fields

    /// A text field that offers dictation took the keyboard. ⌘D reaches it until another takes over.
    func fieldGainedFocus(_ field: FocusedField) {
        focusedField = field
    }

    func fieldLostFocus(targetID: String) {
        if focusedField?.targetID == targetID { focusedField = nil }
    }

    /// ⌘D: starts or stops dictation in the field that has the keyboard. `false` when there is none,
    /// so the key goes on to whoever else wants it.
    func toggleDictationInFocusedField() -> Bool {
        guard let focusedField else { return false }
        focusedField.toggleDictation()
        return true
    }

    // MARK: Tidy up

    func polish(targetID: String, text: String, style: PolishStyle) {
        guard polishingTargetID == nil else { return }
        clearError()
        proposal = nil

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return setError(TextPolishError.emptyInput.localizedDescription, targetID: targetID)
        }
        let resolution = polisherResolution
        guard let polisher = resolution.polisher else {
            return setError(resolution.unavailableReason ?? "No model is available.", targetID: targetID)
        }

        polishingTargetID = targetID
        polishTask = Task { [weak self] in
            let outcome: Result<String, Error>
            do {
                outcome = .success(try await polisher.polish(trimmed, style: style))
            } catch {
                outcome = .failure(error)
            }
            guard let self, !Task.isCancelled, self.polishingTargetID == targetID else { return }
            self.polishingTargetID = nil

            switch outcome {
            case .success(let rewritten) where rewritten == trimmed:
                self.setError("Nothing to change: the text already reads well.", targetID: targetID)
            case .success(let rewritten):
                self.proposal = Proposal(
                    targetID: targetID,
                    original: text,
                    rewritten: rewritten,
                    style: style,
                    engineName: polisher.name
                )
            case .failure(let error):
                self.setError(error.localizedDescription, targetID: targetID)
            }
        }
    }

    func cancelPolish() {
        polishTask?.cancel()
        polishTask = nil
        polishingTargetID = nil
    }

    /// Accepts the pending rewrite into an editor that holds `currentText`, remembering the original
    /// so it can be restored. When the editor no longer holds the text the rewrite was made from
    /// (the person typed or dictated meanwhile) nothing is written: the proposal is dropped and the
    /// editor says so. Returns whether it was written.
    @discardableResult
    func applyProposal(currentText: String, write: (String) -> Void) -> Bool {
        guard let proposal else { return false }
        self.proposal = nil
        guard RewriteRules.canApply(original: proposal.original, current: currentText) else {
            setError(RewriteRules.staleProposalMessage, targetID: proposal.targetID)
            return false
        }
        appliedRewrites[proposal.targetID] = RewriteRules.Applied(before: proposal.original, after: proposal.rewritten)
        write(proposal.rewritten)
        return true
    }

    func discardProposal() {
        proposal = nil
    }

    /// Restores the text from before the last accepted rewrite, while the editor still holds what
    /// that rewrite wrote.
    func revert(targetID: String, currentText: String, write: (String) -> Void) {
        guard let applied = appliedRewrites[targetID], RewriteRules.canRevert(applied, current: currentText) else { return }
        appliedRewrites[targetID] = nil
        write(applied.before)
    }

    /// Drops per-editor state when its editor goes away.
    func forget(targetID: String) {
        fieldLostFocus(targetID: targetID)
        appliedRewrites[targetID] = nil
        if proposal?.targetID == targetID { proposal = nil }
        if polishingTargetID == targetID { cancelPolish() }
        if queuedTargetID == targetID { dropQueuedStart() }
        if dictationTargetID == targetID { endDictation() }
        if improvingTargetID == targetID { cancelImproving() }
        if errorTargetID == targetID { clearError() }
    }

    func clearError() {
        errorMessage = nil
        errorTargetID = nil
    }

    private func setError(_ message: String, targetID: String) {
        errorMessage = message
        errorTargetID = targetID
    }

    // MARK: Snapshots

    /// Puts an editor in a state a still picture could not otherwise reach: listening, a rewrite
    /// waiting, a message. Only the snapshot renderer calls it.
    func applyPreview(listening targetID: String? = nil, proposal: Proposal? = nil, error: (message: String, targetID: String)? = nil) {
        dictationTargetID = targetID
        dictationState = targetID == nil ? .idle : .listening
        self.proposal = proposal
        errorMessage = error?.message
        errorTargetID = error?.targetID
    }
}
