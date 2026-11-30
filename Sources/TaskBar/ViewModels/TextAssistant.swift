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
    private(set) var proposal: Proposal?
    private(set) var errorMessage: String?
    private(set) var errorTargetID: String?
    /// Text as it was before the last accepted rewrite, per editor, for one-step revert.
    private(set) var revertSnapshots: [String: String] = [:]
    /// Snapshots only: draws every field's buttons as if the pointer were over it.
    var showsFieldControlsAlways = false

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let appState: AppState
    @ObservationIgnored private var engine: (any DictationEngine)?
    @ObservationIgnored private var polishTask: Task<Void, Never>?
    @ObservationIgnored private var dictationWriter: ((String) -> Void)?
    @ObservationIgnored private var dictationPlaceCaret: ((Int) -> Void)?
    @ObservationIgnored private var dictationHead = ""
    @ObservationIgnored private var dictationTail = ""
    @ObservationIgnored private var dictationIsSingleLine = false
    @ObservationIgnored private var stopTask: Task<Void, Never>?
    /// The text field that has the keyboard, when it offers dictation. ⌘D starts or stops it.
    @ObservationIgnored private(set) var focusedField: FocusedField?
    /// What the meeting is doing and whether it listens to the person: the microphone of a field is
    /// also the meeting's. Set by the app, which owns the meeting; idle until then.
    @ObservationIgnored var meetingState: () -> (phase: MeetingPhase, hearsMe: Bool) = { (.idle, false) }
    /// The engine a dictation uses. The developer command that drives the fields replaces it with a
    /// scripted one, so what happens to a field can be checked without a voice.
    @ObservationIgnored var makeEngine: @MainActor () -> any DictationEngine = { Dictation.makeEngine() }

    init(settings: SettingsStore, appState: AppState) {
        self.settings = settings
        self.appState = appState
    }

    // MARK: Queries

    func isDictating(_ targetID: String) -> Bool {
        dictationTargetID == targetID && dictationState != .idle
    }

    func isPolishing(_ targetID: String) -> Bool {
        polishingTargetID == targetID
    }

    func proposal(for targetID: String) -> Proposal? {
        proposal?.targetID == targetID ? proposal : nil
    }

    func error(for targetID: String) -> String? {
        errorTargetID == targetID ? errorMessage : nil
    }

    func canRevert(_ targetID: String) -> Bool {
        revertSnapshots[targetID] != nil
    }

    /// What a field's microphone button says: the language, and while a meeting records, that the
    /// meeting hears it too.
    func microphoneHelp(for targetID: String) -> String {
        let language = Dictation.label(for: settings.dictationLocale.identifier(.bcp47))
        let meeting = meetingState()
        return DictationHelp.microphone(
            language: language, isDictating: isDictating(targetID), meeting: meeting.phase, meetingHearsMe: meeting.hearsMe
        )
    }

    /// The engine "Tidy up" would use right now, or why none is available.
    var polisherResolution: PolisherProvider.Resolution {
        PolisherProvider.resolve(preference: settings.polisherPreference)
    }

    // MARK: Dictation

    /// Starts dictating into `text` at `insertionOffset` (a UTF-16 offset; `nil` appends), or
    /// stops when this editor is already dictating. `write` receives the updated text. A field of
    /// one line passes `singleLine`, so nothing dictated ever breaks it, and `placeCaret` to be
    /// told where the caret belongs after each write.
    func toggleDictation(
        targetID: String,
        text: String,
        insertionOffset: Int?,
        singleLine: Bool = false,
        placeCaret: ((Int) -> Void)? = nil,
        write: @escaping (String) -> Void
    ) {
        if dictationState != .idle {
            let wasThisTarget = dictationTargetID == targetID
            stopDictation()
            if wasThisTarget { return }
        }
        clearError()

        let (head, tail) = DictationText.split(text, atUTF16Offset: insertionOffset)
        dictationHead = head
        dictationTail = tail
        dictationIsSingleLine = singleLine
        dictationPlaceCaret = placeCaret
        dictationWriter = write
        dictationTargetID = targetID
        dictationState = .preparing(Self.defaultPreparingStatus)

        Task { await beginDictation(targetID: targetID) }
    }

    func stopDictation() {
        guard dictationState != .idle else { return }
        guard let engine else {
            // Still asking for permission or loading: nothing to flush.
            finishDictation()
            return
        }
        self.engine = nil
        let targetID = dictationTargetID
        dictationState = .preparing(Self.finishingStatus)
        stopTask = Task { [weak self] in
            // The recogniser revises its last words when the audio ends; wait for them so the
            // final text is what stays in the note.
            await engine.stop()
            guard let self else { return }
            self.stopTask = nil
            guard self.dictationTargetID == targetID else { return }
            self.finishDictation()
        }
    }

    /// Stops a dictation into one of a window's fields (ids that start with `prefix`) when the window
    /// goes away without its views being taken apart, as the meeting panel does.
    func stopDictation(inFieldsStartingWith prefix: String) {
        guard dictationTargetID?.hasPrefix(prefix) == true else { return }
        stopDictation()
    }

    /// Stops and returns once the last words are in the text, for a field that is about to use it:
    /// Return in a field that sends what it holds.
    func stopDictationAndWait() async {
        guard dictationState != .idle else { return }
        if stopTask == nil { stopDictation() }
        await stopTask?.value
    }

    /// The person typed in the field while it was being dictated into. What they typed stays, and
    /// nothing more is written over it, whichever words the recogniser still has to deliver.
    func detachDictation(from targetID: String) {
        guard dictationTargetID == targetID else { return }
        dictationWriter = nil
        stopDictation()
    }

    private func beginDictation(targetID: String) async {
        guard AppBundle.isBundled else {
            return failDictation(DictationError.needsBundledApp.localizedDescription, targetID: targetID)
        }

        // System permission dialogs take focus away; keep the popover from closing meanwhile.
        let permission: DictationError? = await appState.holdingOpen {
            guard await DictationPermissions.requestMicrophone() else { return .microphoneDenied }
            if #unavailable(macOS 26.0) {
                guard await DictationPermissions.requestSpeechRecognition() else { return .speechRecognitionDenied }
            }
            return nil
        }
        if let permission {
            return failDictation(permission.localizedDescription, targetID: targetID)
        }
        // The user may have cancelled while a permission prompt was up.
        guard dictationTargetID == targetID, dictationState != .idle else { return }

        let engine = makeEngine()
        self.engine = engine
        do {
            try await engine.start(
                locale: settings.dictationLocale,
                onStatus: { [weak self] status in
                    guard let self, self.dictationTargetID == targetID else { return }
                    self.dictationState = .preparing(status)
                },
                onUpdate: { [weak self] transcript in
                    self?.applyTranscript(transcript, targetID: targetID)
                },
                onFinish: { [weak self] failure in
                    guard let self, self.dictationTargetID == targetID else { return }
                    if let failure { self.setError(failure, targetID: targetID) }
                    self.engine = nil
                    self.finishDictation()
                }
            )
            guard dictationTargetID == targetID, self.engine != nil else {
                // Stopped while the engine was starting up.
                await engine.stop()
                return
            }
            dictationState = .listening
            Log.voice.info("dictation started (\(self.settings.dictationLocale.identifier(.bcp47), privacy: .public))")
        } catch {
            self.engine = nil
            failDictation(error.localizedDescription, targetID: targetID)
        }
    }

    private func applyTranscript(_ transcript: DictationTranscript, targetID: String) {
        guard dictationTargetID == targetID else { return }
        let composition = DictationText.compose(
            head: dictationHead, spoken: transcript.text, tail: dictationTail, singleLine: dictationIsSingleLine
        )
        dictationWriter?(composition.text)
        dictationPlaceCaret?(composition.caretOffset)
    }

    private func failDictation(_ message: String, targetID: String) {
        Log.voice.error("dictation failed: \(message, privacy: .public)")
        setError(message, targetID: targetID)
        finishDictation()
    }

    private func finishDictation() {
        dictationState = .idle
        dictationTargetID = nil
        dictationWriter = nil
        dictationPlaceCaret = nil
        dictationHead = ""
        dictationTail = ""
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

    /// Accepts the pending rewrite, remembering the original so it can be restored.
    func applyProposal(write: (String) -> Void) {
        guard let proposal else { return }
        revertSnapshots[proposal.targetID] = proposal.original
        write(proposal.rewritten)
        self.proposal = nil
    }

    func discardProposal() {
        proposal = nil
    }

    /// Restores the text from before the last accepted rewrite.
    func revert(targetID: String, write: (String) -> Void) {
        guard let original = revertSnapshots.removeValue(forKey: targetID) else { return }
        write(original)
    }

    /// Drops per-editor state when its editor goes away.
    func forget(targetID: String) {
        fieldLostFocus(targetID: targetID)
        revertSnapshots[targetID] = nil
        if proposal?.targetID == targetID { proposal = nil }
        if polishingTargetID == targetID { cancelPolish() }
        if dictationTargetID == targetID { stopDictation() }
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
