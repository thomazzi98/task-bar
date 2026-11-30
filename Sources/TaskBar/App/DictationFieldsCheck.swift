import AppKit
import Foundation
import Observation
import SwiftUI
import TaskBarCore

/// A recogniser that says what the check tells it to: no microphone, no model, no voice. Everything
/// else about a dictation (the assistant, the field, the caret, Return) is the real thing.
@MainActor
private final class ScriptedDictationEngine: DictationEngine {
    private var onUpdate: (@MainActor (DictationTranscript) -> Void)?
    private var onFinish: (@MainActor (String?) -> Void)?
    private(set) var hasStopped = false
    /// What the recogniser settles on when the audio ends: it revises its last words then.
    var finalWhenStopped: String?

    func start(
        locale: Locale,
        onStatus: @escaping @MainActor (String) -> Void,
        onUpdate: @escaping @MainActor (DictationTranscript) -> Void,
        onFinish: @escaping @MainActor (String?) -> Void
    ) async throws {
        self.onUpdate = onUpdate
        self.onFinish = onFinish
    }

    /// Everything heard so far: `final` is settled, `volatile` still changing.
    func hear(final: String = "", volatile: String = "") {
        onUpdate?(DictationTranscript(finalized: final, volatile: volatile))
    }

    func stop() async {
        hasStopped = true
        if let finalWhenStopped { onUpdate?(DictationTranscript(finalized: finalWhenStopped, volatile: "")) }
        onFinish?(nil)
    }
}

@MainActor
@Observable
private final class FieldsCheckModel {
    var title = "Hello world"
    var context = "line one"
    var showsTitle = true
    var submitted: [String] = []
}

/// Three fields as the app lays them out: a quick-add field, a title with Tidy up and a context
/// field of several lines.
private struct FieldsCheckView: View {
    @Bindable var model: FieldsCheckModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            QuickAddField(placeholder: "New task", voiceID: "check-quick") { model.submitted.append($0) }
            if model.showsTitle {
                TextField("Title", text: $model.title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .semibold))
                    .voiceInput(targetID: "check-title", text: $model.title, tidyUp: .title)
                VoiceInputStatus(targetID: "check-title", text: $model.title)
            }
            LabeledFormField(
                label: "Context", prompt: "Context", text: $model.context, lines: 2...4,
                voiceID: "check-context", tidyUp: .meetingContext
            )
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
        DispatchQueue.global().asyncAfter(deadline: .now() + 45) {
            FileHandle.standardError.write(Data("TIMEOUT: the check did not finish in 45 s\n".utf8))
            _exit(2)
        }
        let suite = "taskbar.dictation-fields.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let settings = SettingsStore(defaults: defaults)
        let appState = AppState()
        let assistant = TextAssistant(settings: settings, appState: appState)
        var engines: [ScriptedDictationEngine] = []
        assistant.makeEngine = {
            let engine = ScriptedDictationEngine()
            engines.append(engine)
            return engine
        }
        let model = FieldsCheckModel()

        let panel = PopoverPanel(contentSize: NSSize(width: 404, height: 420))
        panel.setContent(FieldsCheckView(model: model).environment(appState).environment(assistant))
        // Off the screen: the owner may be using this Mac.
        panel.setFrameOrigin(NSPoint(x: -6_000, y: 200))
        panel.orderFrontRegardless()
        panel.makeKey()
        defer { panel.orderOut(nil) }
        await settle()

        let run = Run()
        let driver = Driver(panel: panel)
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
        engines.last?.hear(final: "big")
        await settle()
        run.expect(model.title == "Hello big world", "words are inserted at the caret", detail: model.title)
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
        engines.last?.hear(final: "one\n\ntwo\nthree")
        await settle()
        run.expect(model.title == "Title: one two three", "a title is dictated as one line", detail: model.title)
        await assistant.stopDictationAndWait()

        driver.click(field: 2)
        await settle()
        driver.select(NSRange(location: model.context.utf16.count, length: 0))
        _ = assistant.toggleDictationInFocusedField()
        await settle()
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

        print("\(run.checks - run.failures) of \(run.checks) checks passed")
        if run.failures > 0 { throw Failure(errorDescription: "\(run.failures) check(s) failed.") }
    }

    /// Lets the interface take what happened: a state change, a layout, a field taking a text.
    private static func settle() async {
        try? await Task.sleep(for: .milliseconds(250))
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

        /// Gives the field the keyboard, as a click in it does. A real click cannot be sent: a mouse-down
        /// in a text field waits in a loop of its own for the mouse-up the window has not got yet.
        func click(field index: Int) {
            panel.makeFirstResponder(fields[index])
        }

        /// The microphone is the last button of the field's row, `controlsWidth` wide with Tidy up.
        func clickMicrophone(ofField index: Int, hasTidyUp: Bool) {
            let frame = fields[index].convert(fields[index].bounds, to: nil)
            let trailing = frame.maxX + 2 + (hasTidyUp ? 44 : 22)
            click(at: NSPoint(x: trailing - 11, y: frame.maxY - 8))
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
