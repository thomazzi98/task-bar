import AppKit
import Foundation
import Observation
import SwiftUI
import TaskBarCore

/// A recogniser that says what the check tells it to: no microphone, no model, no voice. Everything
/// else about a dictation (the assistant, the field, the caret, Return) is the real thing.
@MainActor
private final class ScriptedDictationEngine: DictationEngine {
    /// How slow this recogniser is, and whether it fails: real ones take a moment to start (a model
    /// to load, a permission) and a moment to deliver their last words after they are stopped.
    struct Script {
        var startDelay: Duration = .zero
        var startFailure: String?
        var stopDelay: Duration = .zero
    }

    private var onUpdate: (@MainActor (DictationTranscript) -> Void)?
    private var onFinish: (@MainActor (String?) -> Void)?
    let script: Script
    private(set) var hasStopped = false
    private(set) var stopCalls = 0
    /// Whether the microphone is open: started, and not stopped since. A real recogniser that is
    /// stopped before its start has finished opens the microphone when the start finishes, and stays
    /// open until it is stopped again, which is what this does too.
    private(set) var isRunning = false
    /// When, in the order things happened in the check, the start and the stop finished.
    private(set) var startFinishedAt: Int?
    private(set) var stopFinishedAt: Int?
    /// What the recogniser settles on when the audio ends: it revises its last words then.
    var finalWhenStopped: String?

    init(script: Script = Script()) {
        self.script = script
    }

    func start(
        locale: Locale,
        onStatus: @escaping @MainActor (String) -> Void,
        onUpdate: @escaping @MainActor (DictationTranscript) -> Void,
        onFinish: @escaping @MainActor (String?) -> Void
    ) async throws {
        if script.startDelay > .zero { try? await Task.sleep(for: script.startDelay) }
        if let failure = script.startFailure { throw DictationError.engineFailure(failure) }
        self.onUpdate = onUpdate
        self.onFinish = onFinish
        isRunning = true
        startFinishedAt = CheckClock.tick()
    }

    /// Everything heard so far: `final` is settled, `volatile` still changing.
    func hear(final: String = "", volatile: String = "") {
        onUpdate?(DictationTranscript(finalized: final, volatile: volatile))
    }

    func stop() async {
        stopCalls += 1
        hasStopped = true
        isRunning = false
        if script.stopDelay > .zero { try? await Task.sleep(for: script.stopDelay) }
        if let finalWhenStopped { onUpdate?(DictationTranscript(finalized: finalWhenStopped, volatile: "")) }
        onFinish?(nil)
        stopFinishedAt = CheckClock.tick()
    }
}

/// What the meeting is doing, as the assistant asks it: observable, as the real one is, so that a
/// field that shows it follows.
@MainActor
@Observable
private final class MeetingStub {
    var phase = MeetingPhase.idle
    var hearsMe = true
}

/// A model for "Tidy up" that answers as the check says, after the time it says.
private struct ScriptedPolisher: TextPolisher {
    let name = "Scripted model"
    var delay: Duration
    var rewrite: @Sendable (String) -> String

    func polish(_ text: String, style: PolishStyle) async throws -> String {
        try await Task.sleep(for: delay)
        return rewrite(text)
    }
}

/// Puts what happened in an order, across recognisers.
@MainActor
private enum CheckClock {
    private static var now = 0

    static func tick() -> Int {
        now += 1
        return now
    }
}

@MainActor
@Observable
private final class FieldsCheckModel {
    var title = "Hello world"
    var context = "line one"
    /// Empty when the editor appears, so it opens for typing whatever the app's preview setting says.
    var notes = ""
    var showsTitle = true
    var submitted: [String] = []
    /// A field saved on Return or when it is left, as a meeting's title is: what it shows, what was
    /// saved, and how many times.
    var savedDraft = "Planning"
    var saved = "Planning"
    var saves = 0
    var showsSaved = true
    /// A title that starts something, as the Ready card's does, and what each start found in it.
    var readyTitle = ""
    var starts: [String] = []
    /// Whether Start answers Return, as the Ready card's button does. Off for the other cases, where
    /// Return in a field with nothing to send would press it.
    var startIsDefault = false
}

/// A field saved on Return or when it is left, laid out as the title of a saved meeting is.
private struct SavedFieldView: View {
    @Bindable var model: FieldsCheckModel
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Saved title", text: $model.savedDraft)
            .textFieldStyle(.plain)
            .focused($isFocused)
            .voiceInput(targetID: "check-saved", text: $model.savedDraft, onSubmit: save)
            .onChange(of: isFocused) { _, focused in
                if !focused { save() }
            }
            .commitsDictation(targetID: "check-saved", text: model.savedDraft, isFocused: isFocused, commit: save)
    }

    private func save() {
        guard model.savedDraft != model.saved else { return }
        model.saved = model.savedDraft
        model.saves += 1
    }
}

/// The Ready card's title and its Start button: Return in the field and the default button both start.
private struct StartFieldView: View {
    @Bindable var model: FieldsCheckModel
    @Environment(TextAssistant.self) private var assistant

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Meeting title", text: $model.readyTitle)
                .textFieldStyle(.plain)
                .voiceInput(targetID: "check-start", text: $model.readyTitle, onSubmit: start)
            Button("Start", action: start)
                .keyboardShortcut(model.startIsDefault ? .defaultAction : nil)
        }
    }

    private func start() {
        assistant.afterDictation { model.starts.append(model.readyTitle) }
    }
}

/// The fields as the app lays them out: a quick-add field, a title with Tidy up, a context field of
/// several lines and the notes editor.
private struct FieldsCheckView: View {
    @Bindable var model: FieldsCheckModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            QuickAddField(placeholder: "New task", voiceID: "check-quick") { model.submitted.append($0) }
            if model.showsTitle {
                // Together, so that the status sits right under the field and a press can be aimed at it.
                VStack(alignment: .leading, spacing: 0) {
                    TextField("Title", text: $model.title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, weight: .semibold))
                        .voiceInput(targetID: "check-title", text: $model.title, tidyUp: .title)
                    VoiceInputStatus(targetID: "check-title", text: $model.title)
                }
            }
            LabeledFormField(
                label: "Context", prompt: "Context", text: $model.context, lines: 2...4,
                voiceID: "check-context", tidyUp: .meetingContext
            )
            NotesEditorSection(targetID: "check-notes", text: $model.notes)
                .frame(height: 150)
            if model.showsSaved { SavedFieldView(model: model) }
            StartFieldView(model: model)
        }
        .padding(12)
        .frame(width: 380, alignment: .topLeading)
    }
}

/// `--dictation-fields`: dictation into real fields, with events sent to a real window and a
/// scripted recogniser, and what each leaves in the field.
@MainActor
enum DictationFieldsCheck {
    private struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private final class Run {
        var failures = 0
        var checks = 0

        func expect(_ condition: Bool, _ what: String, detail: @autoclosure () -> String = "") {
            checks += 1
            if !condition { failures += 1 }
            print("\(condition ? "PASS" : "FAIL")  \(what)\(condition ? "" : "  (\(detail()))")")
            fflush(stdout)
        }
    }

    static func run() async throws {
        guard AppBundle.isBundled else { throw DictationError.needsBundledApp }
        // A check that hangs must not leave this process behind.
        DispatchQueue.global().asyncAfter(deadline: .now() + 120) {
            FileHandle.standardError.write(Data("TIMEOUT: the check did not finish in 120 s\n".utf8))
            _exit(2)
        }
        let suite = "taskbar.dictation-fields.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let settings = SettingsStore(defaults: defaults)
        let appState = AppState()
        let assistant = TextAssistant(settings: settings, appState: appState)
        var engines: [ScriptedDictationEngine] = []
        // The recognisers the next dictations get, in order; one that is not scripted is instant.
        var scripts: [ScriptedDictationEngine.Script] = []
        assistant.makeEngine = {
            let engine = ScriptedDictationEngine(script: scripts.isEmpty ? ScriptedDictationEngine.Script() : scripts.removeFirst())
            engines.append(engine)
            return engine
        }
        // Nobody is there to answer a permission prompt.
        assistant.requestPermissions = { nil }
        let model = FieldsCheckModel()

        let panel = PopoverPanel(contentSize: NSSize(width: 404, height: 640))
        panel.setContent(FieldsCheckView(model: model).environment(appState).environment(assistant).environment(settings))
        // Off the screen: the owner may be using this Mac.
        panel.setFrameOrigin(NSPoint(x: -6_000, y: 200))
        panel.orderFrontRegardless()
        panel.makeKey()
        defer { panel.orderOut(nil) }
        await settle()

        let run = Run()
        let driver = Driver(panel: panel)
        /// Waits for a dictation that was just started to be listening, so that what the recogniser is
        /// told next reaches the recogniser it was meant for: how long a start takes depends on how busy
        /// the Mac is, and a fixed wait is not enough when it is very.
        func listening() async {
            for _ in 0..<100 {
                guard case .preparing = assistant.dictationState else { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        run.expect(panel.isKeyWindow, "the panel is the key window")

        // Which field has the keyboard is noticed, and ⌘D reaches it.
        driver.click(field: 1)
        await settle()
        run.expect(assistant.focusedField?.targetID == "check-title", "clicking the title makes it the focused field",
                   detail: "\(assistant.focusedField?.targetID ?? "none")")

        // Words go in at the caret, and the caret ends up after them.
        driver.select(NSRange(location: 5, length: 0))
        run.expect(assistant.toggleDictationInFocusedField(), "⌘D starts dictation in the focused field")
        await settle()
        run.expect(assistant.isDictating("check-title"), "dictation is running in the title")
        await listening()
        engines.last?.hear(final: "big")
        await settle()
        run.expect(model.title == "Hello big world", "words are inserted at the caret", detail: model.title)
        await listening()
        engines.last?.hear(final: "big ", volatile: "red")
        await settle()
        run.expect(model.title == "Hello big red world", "the words heard so far replace the last ones", detail: model.title)
        // The text after the caret already began with a space, so the caret is right after "red".
        run.expect(driver.editor?.selectedRange() == NSRange(location: "Hello big red".utf16.count, length: 0),
                   "the caret is after what was dictated", detail: "\(String(describing: driver.editor?.selectedRange()))")

        // Typing takes over: nothing more is written over it.
        driver.typeText("!")
        await settle()
        run.expect(!assistant.isDictating("check-title"), "typing in the field ends the dictation")
        let typed = model.title
        await listening()
        engines.last?.hear(final: "big red late words")
        await settle()
        run.expect(model.title == typed && typed.contains("!"), "words that arrive after typing do not overwrite it", detail: model.title)

        // A selected text is added to, never replaced: nothing the person wrote is lost.
        model.title = "Hello world"
        await settle()
        driver.click(field: 1)
        await settle()
        driver.select(NSRange(location: 0, length: 5))
        _ = assistant.toggleDictationInFocusedField()
        await settle()
        await listening()
        engines.last?.hear(final: "big")
        await settle()
        run.expect(model.title == "Hello big world", "words are added after a selection and do not replace it", detail: model.title)
        await assistant.stopDictationAndWait()

        // A field of one line never gets a break; one of several keeps it.
        model.title = "Title:"
        await settle()
        driver.click(field: 1)
        await settle()
        driver.select(NSRange(location: model.title.utf16.count, length: 0))
        _ = assistant.toggleDictationInFocusedField()
        await settle()
        await listening()
        engines.last?.hear(final: "one\n\ntwo\nthree")
        await settle()
        run.expect(model.title == "Title: one two three", "a title is dictated as one line", detail: model.title)
        await assistant.stopDictationAndWait()

        driver.click(field: 2)
        await settle()
        driver.select(NSRange(location: model.context.utf16.count, length: 0))
        _ = assistant.toggleDictationInFocusedField()
        await settle()
        await listening()
        engines.last?.hear(final: "first\nsecond")
        await settle()
        run.expect(model.context == "line one first\nsecond", "a field of several lines keeps the breaks", detail: model.context)

        // Starting in another field stops the first: one dictation at a time.
        let beforeSwitch = engines.count
        driver.click(field: 0)
        await settle()
        _ = assistant.toggleDictationInFocusedField()
        await settle()
        run.expect(engines.count == beforeSwitch + 1 && engines[beforeSwitch - 1].hasStopped, "a second dictation stops the first")
        run.expect(assistant.dictationTargetID == "check-quick", "the new dictation is in the field that was asked")

        // The microphone button: a click on it starts and stops, and the field keeps the keyboard.
        await assistant.stopDictationAndWait()
        driver.click(field: 1)
        await settle()
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await settle()
        run.expect(assistant.isDictating("check-title"), "a click on the microphone starts dictation")
        run.expect(assistant.focusedField?.targetID == "check-title", "the click does not take the keyboard from the field")
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await settle()
        run.expect(!assistant.isDictating("check-title"), "a second click stops it")

        // Return in a field that sends what it holds waits for the last words, sends them, and
        // leaves nothing behind for the dictation to bring back.
        driver.click(field: 0)
        await settle()
        driver.typeText("buy")
        driver.clickMicrophone(ofField: 0, hasTidyUp: false)
        await settle()
        await listening()
        let sender = engines.last
        sender?.finalWhenStopped = "milk"
        sender?.hear(volatile: "mil")
        await settle()
        driver.press(keyCode: 36, characters: "\r")
        await settle()
        await settle()
        run.expect(model.submitted == ["buy milk"], "Return sends the words the recogniser settled on", detail: "\(model.submitted)")
        run.expect(driver.editor?.string.isEmpty ?? true, "the field is empty after it was sent", detail: "\(driver.editor?.string ?? "")")
        sender?.hear(final: "milk again")
        await settle()
        run.expect(driver.editor?.string.isEmpty ?? true, "nothing comes back into the field afterwards")

        // A field that goes away in the middle of a dictation stops the recogniser.
        driver.click(field: 1)
        await settle()
        _ = assistant.toggleDictationInFocusedField()
        await settle()
        let leaving = engines.last
        model.showsTitle = false
        await settle()
        await settle()
        run.expect(leaving?.hasStopped == true, "the recogniser stops when its field goes away")
        run.expect(assistant.dictationState == .idle, "and the assistant is idle")

        model.showsTitle = true
        await settle()

        // A dictation that was stopped or replaced while it was still starting leaves nothing open.
        // Real recognisers take a moment to start; this one takes as long as the script says.
        let slow = ScriptedDictationEngine.Script(startDelay: .milliseconds(250))
        // Every field's buttons answer clicks, as when the pointer is over them: the check has no pointer.
        assistant.showsFieldControlsAlways = true
        for (label, gaps) in [("two clicks", [30]), ("three clicks", [30, 30]), ("four clicks", [30, 30, 30]),
                              ("five quick clicks", [15, 15, 15, 15]), ("a wait and two more", [400, 30])] {
            driver.click(field: 1)
            await settle()
            let first = engines.count
            scripts = Array(repeating: slow, count: 8)
            driver.clickMicrophone(ofField: 1, hasTidyUp: true)
            for gap in gaps {
                await pause(gap)
                driver.clickMicrophone(ofField: 1, hasTidyUp: true)
            }
            await pause(900)
            let started = Array(engines[first...])
            let running = started.filter(\.isRunning)
            let isOn = (gaps.count + 1) % 2 == 1
            run.expect(running.count == (isOn ? 1 : 0), "after \(label) \(isOn ? "one recogniser" : "none") is open",
                       detail: "\(running.count) of \(started.count) open")
            if isOn {
                run.expect(running.first === engines.last && assistant.dictationState == .listening
                           && assistant.dictationTargetID == "check-title",
                           "\(label): the one that is open is the one the assistant names",
                           detail: "\(assistant.dictationState) \(assistant.dictationTargetID ?? "none")")
            }
            await assistant.stopDictationAndWait()
            await pause(300)
            run.expect(started.allSatisfy { !$0.isRunning && $0.stopCalls <= 1 }, "\(label): stopping leaves none open and none stopped twice",
                       detail: "\(started.map { "\($0.isRunning) \($0.stopCalls)" })")
        }
        scripts = []

        // A start that fails after another has begun does not end that one, or blame it.
        driver.click(field: 1)
        await settle()
        scripts = [.init(startDelay: .milliseconds(400), startFailure: "the first one failed"), .init()]
        let firstFailing = engines.count
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await pause(40)
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await pause(40)
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await pause(700)
        run.expect(assistant.isDictating("check-title") && assistant.dictationState == .listening,
                   "a start that fails later does not end the dictation that replaced it", detail: "\(assistant.dictationState)")
        run.expect(assistant.error(for: "check-title") == nil, "and says nothing about it", detail: "\(assistant.error(for: "check-title") ?? "")")
        run.expect(engines[firstFailing...].filter(\.isRunning).count == 1 && engines.last?.isRunning == true,
                   "and the recogniser of the one that runs is open")
        await assistant.stopDictationAndWait()

        // The same around the permission prompt: a refusal that comes after another dictation began.
        var answers: [(Duration, DictationError?)] = [(.milliseconds(500), .microphoneDenied), (.milliseconds(40), nil)]
        assistant.requestPermissions = {
            let (wait, answer) = answers.isEmpty ? (Duration.zero, nil) : answers.removeFirst()
            try? await Task.sleep(for: wait)
            return answer
        }
        let beforePermission = engines.count
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await pause(40)
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await pause(40)
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await pause(800)
        run.expect(assistant.isDictating("check-title") && assistant.dictationState == .listening,
                   "a refusal that arrives after another dictation began does not end it", detail: "\(assistant.dictationState)")
        run.expect(assistant.error(for: "check-title") == nil, "and is not shown", detail: "\(assistant.error(for: "check-title") ?? "")")
        run.expect(engines.count == beforePermission + 1 && engines.last?.isRunning == true, "and exactly one recogniser was made, and is open")
        await assistant.stopDictationAndWait()
        assistant.requestPermissions = { nil }

        // A second stop while the last words are on their way does not drop them, whichever way it comes.
        model.title = "buy"
        await settle()
        driver.click(field: 1)
        await settle()
        driver.select(NSRange(location: 3, length: 0))
        scripts = [.init(stopDelay: .milliseconds(400))]
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await settle()
        await listening()
        let slowStop = engines.last
        slowStop?.finalWhenStopped = "milk"
        slowStop?.hear(volatile: "mil")
        await settle()
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await pause(60)
        run.expect(assistant.dictationState == .preparing(TextAssistant.finishingStatus), "the first click starts finishing",
                   detail: "\(assistant.dictationState)")
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        assistant.stopDictation()
        _ = assistant.toggleDictationInFocusedField()
        driver.press(keyCode: 36, characters: "\r")
        await pause(700)
        run.expect(model.title == "buy milk", "a second click, Escape, ⌘D and Return while finishing keep the last words", detail: model.title)
        run.expect(slowStop?.stopCalls == 1, "and the recogniser is stopped once", detail: "\(slowStop?.stopCalls ?? -1)")
        run.expect(assistant.dictationState == .idle, "and the assistant is idle after them", detail: "\(assistant.dictationState)")

        // Starting in another field waits for the first field's last words, then starts.
        model.title = "buy"
        model.context = "line one"
        await settle()
        driver.click(field: 1)
        await settle()
        driver.select(NSRange(location: 3, length: 0))
        scripts = [.init(stopDelay: .milliseconds(400)), .init()]
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await settle()
        await listening()
        let leavingField = engines.last
        leavingField?.finalWhenStopped = "milk"
        leavingField?.hear(volatile: "mil")
        await settle()
        let beforeNext = engines.count
        driver.clickMicrophone(ofField: 2, hasTidyUp: true)
        await pause(100)
        run.expect(engines.count == beforeNext && assistant.isDictating("check-context"),
                   "another field's microphone waits, and the field shows it is dictating", detail: "\(engines.count - beforeNext)")
        await pause(700)
        run.expect(model.title == "buy milk", "the first field gets its last words before the second starts", detail: model.title)
        run.expect(engines.count == beforeNext + 1 && assistant.dictationTargetID == "check-context"
                   && assistant.dictationState == .listening, "then the second field is listening",
                   detail: "\(engines.count - beforeNext) \(assistant.dictationState)")
        if let next = engines.last, let leavingField, let stopped = leavingField.stopFinishedAt, let started = next.startFinishedAt {
            run.expect(started > stopped, "and its recogniser started after the first one finished")
        } else {
            run.expect(false, "and its recogniser started after the first one finished", detail: "an engine is missing")
        }
        await assistant.stopDictationAndWait()

        // A click on the waiting field again takes it back.
        scripts = [.init(stopDelay: .milliseconds(400))]
        driver.click(field: 1)
        await settle()
        driver.clickMicrophone(ofField: 1, hasTidyUp: true)
        await settle()
        let beforeCancel = engines.count
        driver.clickMicrophone(ofField: 2, hasTidyUp: true)
        await pause(60)
        driver.clickMicrophone(ofField: 2, hasTidyUp: true)
        await pause(700)
        run.expect(engines.count == beforeCancel && assistant.dictationState == .idle && !assistant.isDictating("check-context"),
                   "a second click on the field that is waiting takes its dictation back",
                   detail: "\(engines.count - beforeCancel) \(assistant.dictationState)")

        // Return in a field that has nothing to send ends the dictation in that field, and only there.
        driver.click(field: 2)
        await settle()
        driver.select(NSRange(location: model.context.utf16.count, length: 0))
        _ = assistant.toggleDictationInFocusedField()
        await settle()
        run.expect(assistant.isDictating("check-context"), "a dictation runs in the context field")
        driver.click(field: 1)
        await settle()
        driver.press(keyCode: 36, characters: "\r")
        await settle()
        run.expect(assistant.isDictating("check-context") && assistant.dictationState == .listening,
                   "Return in another field does not stop it", detail: "\(assistant.dictationState)")
        _ = assistant.toggleDictationInFocusedField()
        await settle()
        run.expect(assistant.isDictating("check-title"), "a dictation runs in the title", detail: "\(assistant.dictationTargetID ?? "none")")
        driver.press(keyCode: 36, characters: "\r")
        await settle()
        run.expect(!assistant.isDictating("check-title"), "Return in the field that is dictating stops it")
        await assistant.stopDictationAndWait()

        // Tidy up: one at a time, never over what changed since, and undone only while it stands.
        assistant.resolvePolisher = {
            PolisherProvider.Resolution(
                polisher: ScriptedPolisher(delay: .milliseconds(300)) { "Rewritten: \($0)" }, unavailableReason: nil
            )
        }
        model.title = "Hello world"
        model.context = "line one"
        model.notes = "some notes"
        await settle()
        driver.click(field: 1)
        await settle()
        driver.clickButton(ofField: 1, slots: 2, fromEnd: 1)
        await pause(80)
        run.expect(assistant.isPolishing("check-title") && assistant.isTidyingUp, "the wand of the title starts a rewrite")
        driver.clickButton(ofField: 2, slots: 2, fromEnd: 1)
        await pause(80)
        run.expect(!assistant.isPolishing("check-context") && assistant.isPolishing("check-title"),
                   "another field's wand does not start a second rewrite while one runs")
        await pause(500)
        run.expect(assistant.proposal(for: "check-title")?.rewritten == "Rewritten: Hello world", "the rewrite of the title arrives",
                   detail: "\(assistant.proposal(for: "check-title")?.rewritten ?? "none")")
        run.expect(!assistant.isTidyingUp, "and nothing is being rewritten after it")

        // Text typed after the proposal was made is the person's: Apply writes nothing over it.
        driver.click(field: 1)
        await settle()
        driver.select(NSRange(location: model.title.utf16.count, length: 0))
        driver.typeText("!")
        await settle()
        driver.clickApplyOfProposal(belowField: 1)
        await settle()
        run.expect(model.title == "Hello world!", "Apply does not write over text typed since the rewrite was made", detail: model.title)
        run.expect(assistant.proposal(for: "check-title") == nil, "and the proposal is gone")
        run.expect(assistant.error(for: "check-title") == RewriteRules.staleProposalMessage, "and the field says to tidy up again",
                   detail: "\(assistant.error(for: "check-title") ?? "none")")
        run.expect(!assistant.canRevert("check-title", currentText: model.title), "and there is nothing to undo")

        // Tidied again, with nothing typed meanwhile, it is applied, and the arrow to undo it appears.
        assistant.clearError()
        await settle()
        let plainWidth = driver.fields[1].bounds.width
        driver.clickButton(ofField: 1, slots: 2, fromEnd: 1)
        await pause(600)
        driver.clickApplyOfProposal(belowField: 1)
        await settle()
        run.expect(model.title == "Rewritten: Hello world!", "Apply writes the rewrite when the text is what it was made from", detail: model.title)
        run.expect(assistant.canRevert("check-title", currentText: model.title), "and the rewrite can be undone")
        run.expect(driver.fields[1].bounds.width < plainWidth, "and the field has made room for the arrow that undoes it",
                   detail: "\(driver.fields[1].bounds.width) against \(plainWidth)")

        // Typed after the rewrite: the arrow goes, and the old text is not put back over what was typed.
        driver.click(field: 1)
        await settle()
        driver.select(NSRange(location: model.title.utf16.count, length: 0))
        driver.typeText("?")
        await settle()
        run.expect(!assistant.canRevert("check-title", currentText: model.title), "the rewrite cannot be undone once the text changed")
        run.expect(driver.fields[1].bounds.width == plainWidth, "and the arrow's room is given back",
                   detail: "\(driver.fields[1].bounds.width) against \(plainWidth)")
        assistant.revert(targetID: "check-title", currentText: model.title) { model.title = $0 }
        run.expect(model.title == "Rewritten: Hello world!?", "undoing it anyway changes nothing", detail: model.title)

        // Typed back to what the rewrite wrote, it can be undone again; the arrow undoes it.
        model.title = "Rewritten: Hello world!"
        await settle()
        run.expect(assistant.canRevert("check-title", currentText: model.title), "the text that the rewrite wrote can be undone again")
        driver.clickButton(ofField: 1, slots: 3, fromEnd: 2)
        await settle()
        run.expect(model.title == "Hello world!", "a click on the arrow puts back the text from before the rewrite", detail: model.title)
        run.expect(!assistant.canRevert("check-title", currentText: model.title), "and there is nothing more to undo")

        // The same in the notes editor.
        driver.focusNotes()
        await settle()
        assistant.polish(targetID: "check-notes", text: model.notes, style: .note)
        await pause(60)
        let notesFrame = driver.notesEditorFrame
        driver.selectInNotes(NSRange(location: model.notes.utf16.count, length: 0))
        driver.typeInNotes("!")
        await pause(500)
        run.expect(model.notes == "some notes!", "typing in the notes while it is rewritten reaches the note", detail: model.notes)
        run.expect(assistant.proposal(for: "check-notes") != nil, "the rewrite of the notes arrives")
        if let notesFrame { driver.clickApplyOfNotesProposal(editorFrame: notesFrame) }
        await settle()
        run.expect(model.notes == "some notes!", "Apply does not write over what was typed in the notes", detail: model.notes)
        run.expect(assistant.error(for: "check-notes") == RewriteRules.staleProposalMessage, "and the notes say to tidy up again",
                   detail: "\(assistant.error(for: "check-notes") ?? "none")")
        assistant.clearError()
        assistant.polish(targetID: "check-notes", text: model.notes, style: .note)
        await pause(600)
        if let notesFrame { driver.clickApplyOfNotesProposal(editorFrame: notesFrame) }
        await settle()
        run.expect(model.notes == "Rewritten: some notes!", "Apply writes the rewrite into the notes when nothing changed", detail: model.notes)
        run.expect(assistant.canRevert("check-notes", currentText: model.notes), "and the notes can be restored")
        driver.focusNotes()
        driver.selectInNotes(NSRange(location: model.notes.utf16.count, length: 0))
        driver.typeInNotes("?")
        await settle()
        run.expect(!assistant.canRevert("check-notes", currentText: model.notes), "but not once the notes changed after it", detail: model.notes)

        // A field that is saved on Return or when it is left keeps what the microphone wrote into it
        // without the keyboard: the button works on a field that has none.
        driver.click(field: 1)
        await settle()
        let savesBefore = model.saves
        driver.clickMicrophone(ofField: 3, hasTidyUp: false)
        await settle()
        run.expect(assistant.isDictating("check-saved") && assistant.focusedField?.targetID == "check-title",
                   "the microphone of a field that has no keyboard dictates into it")
        await listening()
        engines.last?.finalWhenStopped = "review friday"
        engines.last?.hear(final: "review")
        await settle()
        run.expect(model.savedDraft == "Planning review", "words are appended to a field without focus", detail: model.savedDraft)
        run.expect(model.saves == savesBefore, "and it is not saved word by word while they come", detail: "\(model.saves - savesBefore) saves")
        driver.clickMicrophone(ofField: 3, hasTidyUp: false)
        await pause(600)
        run.expect(model.savedDraft == "Planning review friday", "the last words come in when the dictation ends", detail: model.savedDraft)
        run.expect(model.saved == model.savedDraft && model.saves == savesBefore + 1,
                   "and the field is saved once, with them, though it never had the keyboard",
                   detail: "\(model.saved), \(model.saves - savesBefore) saves")

        // Words that come into a field nobody is typing in, such as a better version of what was said, are saved.
        model.savedDraft = "Planning review Friday, with Ana"
        await settle()
        run.expect(model.saved == "Planning review Friday, with Ana", "a text written into the field later is saved too", detail: model.saved)

        // Typing is saved when the field is left, as before.
        driver.click(field: 3)
        await settle()
        driver.select(NSRange(location: model.savedDraft.utf16.count, length: 0))
        driver.typeText("!")
        await settle()
        run.expect(model.saved == "Planning review Friday, with Ana", "typing is not saved at every key", detail: model.saved)
        driver.click(field: 1)
        await settle()
        run.expect(model.saved == "Planning review Friday, with Ana!", "leaving the field saves what was typed", detail: model.saved)

        // Leaving the screen (Back, Escape) in the middle of a dictation keeps what is in the field.
        driver.clickMicrophone(ofField: 3, hasTidyUp: false)
        await settle()
        await listening()
        engines.last?.hear(final: "and Bob")
        await settle()
        model.showsSaved = false
        await settle()
        run.expect(model.saved == "Planning review Friday, with Ana! and Bob", "a field that goes away keeps what was dictated into it",
                   detail: model.saved)
        run.expect(assistant.dictationState == .idle, "and its dictation is over", detail: "\(assistant.dictationState)")
        model.showsSaved = true
        await settle()

        // Return in a title that starts something, and its Start button, wait for the last words and start once.
        model.startIsDefault = true
        model.readyTitle = "buy"
        await settle()
        driver.click(field: 4)
        await settle()
        driver.select(NSRange(location: 3, length: 0))
        driver.clickMicrophone(ofField: 4, hasTidyUp: false)
        await settle()
        await listening()
        engines.last?.finalWhenStopped = "milk"
        engines.last?.hear(volatile: "mil")
        await settle()
        driver.press(keyCode: 36, characters: "\r")
        await pause(600)
        run.expect(model.starts == ["buy milk"], "Return while dictating starts once, with the last words in the title", detail: "\(model.starts)")
        model.starts = []
        model.readyTitle = "call"
        await settle()
        driver.click(field: 4)
        await settle()
        driver.select(NSRange(location: 4, length: 0))
        driver.clickMicrophone(ofField: 4, hasTidyUp: false)
        await settle()
        await listening()
        engines.last?.finalWhenStopped = "Ana"
        engines.last?.hear(volatile: "an")
        await settle()
        driver.clickButton(belowField: 4)
        await pause(600)
        run.expect(model.starts == ["call Ana"], "the Start button while dictating waits for the last words and starts once", detail: "\(model.starts)")
        model.starts = []
        driver.click(field: 4)
        await settle()
        driver.press(keyCode: 36, characters: "\r")
        await settle()
        run.expect(model.starts == ["call Ana"], "Return with nothing being dictated starts once, at once", detail: "\(model.starts)")
        model.startIsDefault = false

        // Words that come in quick succession, before the field has taken the first of them, leave the
        // caret after the last, not after one of the earlier ones.
        model.title = "Hello world"
        await settle()
        driver.click(field: 1)
        await settle()
        driver.select(NSRange(location: 5, length: 0))
        _ = assistant.toggleDictationInFocusedField()
        await settle()
        await listening()
        for words in ["big", "big red", "big red fox"] { engines.last?.hear(final: words) }
        await settle()
        run.expect(model.title == "Hello big red fox world", "quick words all arrive", detail: model.title)
        run.expect(driver.editor?.selectedRange() == NSRange(location: "Hello big red fox".utf16.count, length: 0),
                   "and the caret is after the last of them", detail: "\(String(describing: driver.editor?.selectedRange()))")
        await assistant.stopDictationAndWait()

        // While a meeting records and hears the person, a line under the field says what is dictated goes
        // into its transcript. It takes room under the field, so what lies below moves down when it shows.
        let meeting = MeetingStub()
        assistant.meetingState = { (meeting.phase, meeting.hearsMe) }
        func contextTop() -> CGFloat { driver.fields[2].convert(driver.fields[2].bounds, to: nil).maxY }
        model.title = "Hello world"
        await settle()
        let restingTop = contextTop()
        driver.click(field: 1)
        await settle()
        _ = assistant.toggleDictationInFocusedField()
        await settle()
        run.expect(assistant.isDictating("check-title") && assistant.meetingNotice() == nil && contextTop() == restingTop,
                   "with no meeting recording a dictation shows no line", detail: "\(contextTop()) against \(restingTop)")
        meeting.phase = .recording
        await settle()
        run.expect(assistant.meetingNotice()?.contains("transcript") == true && contextTop() < restingTop,
                   "while a meeting records, a line says what is dictated goes into its transcript",
                   detail: "\(contextTop()) against \(restingTop)")
        meeting.phase = .paused
        await settle()
        run.expect(assistant.meetingNotice() == nil && contextTop() == restingTop, "and no line while the meeting is paused",
                   detail: "\(contextTop()) against \(restingTop)")
        meeting.phase = .recording
        meeting.hearsMe = false
        await settle()
        run.expect(assistant.meetingNotice() == nil && contextTop() == restingTop, "or while its microphone is muted",
                   detail: "\(contextTop()) against \(restingTop)")
        meeting.hearsMe = true
        await settle()
        run.expect(contextTop() < restingTop, "and the line comes back when it listens again", detail: "\(contextTop()) against \(restingTop)")
        await assistant.stopDictationAndWait()
        await settle()
        run.expect(contextTop() == restingTop, "and it goes when the dictation ends", detail: "\(contextTop()) against \(restingTop)")
        assistant.meetingState = { (.idle, false) }

        // ⌘D works in the notes editor too, sent as the application sends it: to the window first.
        panel.onCommandKey = { key in key == "d" ? assistant.toggleDictationInFocusedField() : false }
        model.notes = "some notes"
        await settle()
        driver.click(field: 1)
        await settle()
        run.expect(assistant.focusedField?.targetID == "check-title", "the title has the keyboard")
        driver.focusNotes()
        await settle()
        run.expect(assistant.focusedField?.targetID == "check-notes", "the notes editor is the focused field while it has the keyboard",
                   detail: "\(assistant.focusedField?.targetID ?? "none")")
        driver.selectInNotes(NSRange(location: 4, length: 0))
        run.expect(driver.pressCommand("d"), "⌘D in the notes editor is taken")
        await settle()
        run.expect(assistant.isDictating("check-notes"), "and starts dictation in it", detail: "\(assistant.dictationTargetID ?? "none")")
        await listening()
        engines.last?.hear(final: "more")
        await settle()
        run.expect(model.notes == "some more notes", "the words go in at the caret", detail: model.notes)
        run.expect(driver.pressCommand("d"), "⌘D again is taken")
        await pause(600)
        run.expect(assistant.dictationState == .idle, "and stops it", detail: "\(assistant.dictationState)")
        driver.click(field: 1)
        await settle()
        run.expect(assistant.focusedField?.targetID == "check-title", "a click in another field takes ⌘D from the notes editor",
                   detail: "\(assistant.focusedField?.targetID ?? "none")")

        print("\(run.checks - run.failures) of \(run.checks) checks passed")
        if run.failures > 0 { throw Failure(errorDescription: "\(run.failures) check(s) failed.") }
    }

    /// Lets the interface take what happened: a state change, a layout, a field taking a text.
    private static func settle() async {
        try? await Task.sleep(for: .milliseconds(250))
    }

    private static func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    /// Sends real events to the panel, which is as near to a person as a program gets.
    @MainActor
    private struct Driver {
        let panel: NSPanel

        /// The text fields, top to bottom.
        var fields: [NSView] {
            var found: [NSView] = []
            func visit(_ view: NSView) {
                if NSStringFromClass(type(of: view)).contains("AppKitTextField") { found.append(view) }
                view.subviews.forEach(visit)
            }
            if let root = panel.contentView { visit(root) }
            return found.sorted { $0.convert($0.bounds, to: nil).maxY > $1.convert($1.bounds, to: nil).maxY }
        }

        var editor: NSTextView? { panel.firstResponder as? NSTextView }

        /// The notes editor's own text view, which is not a field's editor.
        var notesEditor: NSTextView? {
            var found: NSTextView?
            func visit(_ view: NSView) {
                if found == nil, let textView = view as? NSTextView, !textView.isFieldEditor { found = textView }
                view.subviews.forEach(visit)
            }
            if let root = panel.contentView { visit(root) }
            return found
        }

        /// Gives the field the keyboard, as a click in it does. A real click cannot be sent: a mouse-down
        /// in a text field waits in a loop of its own for the mouse-up the window has not got yet.
        func click(field index: Int) {
            panel.makeFirstResponder(fields[index])
        }

        /// The microphone is the last button of the field's row, `controlsWidth` wide with Tidy up.
        func clickMicrophone(ofField index: Int, hasTidyUp: Bool) {
            clickButton(ofField: index, slots: hasTidyUp ? 2 : 1, fromEnd: 0)
        }

        /// A button of a field's row: the field reserves a slot of 22 points for each of its `slots`
        /// (revert, Tidy up, microphone, in that order) and the last is `fromEnd` 0.
        func clickButton(ofField index: Int, slots: Int, fromEnd: Int) {
            let frame = fields[index].convert(fields[index].bounds, to: nil)
            let trailing = frame.maxX + 2 + CGFloat(slots) * 22
            click(at: NSPoint(x: trailing - 11 - CGFloat(fromEnd) * 22, y: frame.maxY - 8))
        }

        /// ⌘ and a key, handed to the window as the application hands a key press to the key window
        /// before any view sees it. Whether it was taken.
        func pressCommand(_ key: String) -> Bool {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: 2
            ) else { return false }
            return panel.performKeyEquivalent(with: event)
        }

        /// A button laid out right under a field, at its left edge.
        func clickButton(belowField index: Int) {
            let frame = fields[index].convert(fields[index].bounds, to: nil)
            click(at: NSPoint(x: frame.minX + 20, y: frame.minY - 4 - 12))
        }

        /// Gives the notes editor the keyboard, as a click in it does.
        func focusNotes() {
            if let notesEditor { panel.makeFirstResponder(notesEditor) }
        }

        /// Where the notes editor is, in the window.
        var notesEditorFrame: NSRect? {
            notesEditor?.enclosingScrollView.map { $0.convert($0.bounds, to: nil) }
        }

        func selectInNotes(_ range: NSRange) {
            notesEditor?.setSelectedRange(range)
        }

        /// What typing a character in the notes does.
        func typeInNotes(_ text: String) {
            guard let notesEditor else { return }
            notesEditor.insertText(text, replacementRange: notesEditor.selectedRange())
        }

        /// The Apply button of the rewrite shown under a field: the right end of a header that sits right
        /// under it. Looked for by place, because a SwiftUI button is not a view and this check has no
        /// accessibility client to ask.
        func clickApplyOfProposal(belowField index: Int) {
            let frame = fields[index].convert(fields[index].bounds, to: nil)
            let trailing = (panel.contentView?.bounds.width ?? 404) - 12 - 10
            click(at: NSPoint(x: trailing - 20, y: frame.minY - 4 - 17))
        }

        /// The Apply button of a rewrite shown in the notes editor, whose header takes the place of the
        /// editor's top. `editorFrame` is where the editor was.
        func clickApplyOfNotesProposal(editorFrame: NSRect) {
            click(at: NSPoint(x: editorFrame.maxX - 10 - 20, y: editorFrame.maxY - 17))
        }

        func click(at point: NSPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) else { continue }
                panel.sendEvent(event)
            }
        }

        func select(_ range: NSRange) {
            editor?.setSelectedRange(range)
        }

        /// What typing a character does in the field.
        func typeText(_ text: String) {
            editor?.insertText(text, replacementRange: editor?.selectedRange() ?? NSRange(location: 0, length: 0))
        }

        func press(keyCode: UInt16, characters: String) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
                ) else { continue }
                panel.sendEvent(event)
            }
        }
    }
}
