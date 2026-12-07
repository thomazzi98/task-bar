import Foundation
import TaskBarCore

/// A recogniser that says what the check tells it to and "hears" a file: no microphone, no model.
/// Everything else about a dictation (the assistant, Whisper, the field rules) is the real thing.
@MainActor
private final class ScriptedSpeechEngine: DictationEngine {
    private var onUpdate: (@MainActor (DictationTranscript) -> Void)?
    private var onFinish: (@MainActor (String?) -> Void)?
    private let samples: [Int16]
    private var keeps = false
    /// What the live recogniser settles on when the audio ends.
    let appleWords: String
    /// Throws from `start`, as a recogniser does when the speech model cannot be loaded.
    let failsToStart: Bool

    init(samples: [Int16], appleWords: String, failsToStart: Bool = false) {
        self.samples = samples
        self.appleWords = appleWords
        self.failsToStart = failsToStart
    }

    struct StartFailure: LocalizedError {
        var errorDescription: String? { "the scripted recogniser could not start" }
    }

    func start(
        locale: Locale,
        onStatus: @escaping @MainActor (String) -> Void,
        onUpdate: @escaping @MainActor (DictationTranscript) -> Void,
        onFinish: @escaping @MainActor (String?) -> Void
    ) async throws {
        if failsToStart { throw StartFailure() }
        self.onUpdate = onUpdate
        self.onFinish = onFinish
    }

    func hear() {
        onUpdate?(DictationTranscript(finalized: "", volatile: appleWords))
    }

    func stop() async {
        onUpdate?(DictationTranscript(finalized: appleWords, volatile: ""))
        // As the real engines do: the dictation is over for the assistant when the results run out.
        onFinish?(nil)
    }

    func keepSpeech() { keeps = true }
    func keptSpeech() -> [Int16] { keeps ? samples : [] }
}

/// The recogniser the next dictation gets, and the one the last dictation got.
@MainActor
private final class ScriptedEngines {
    var next: () -> ScriptedSpeechEngine
    private(set) var current: ScriptedSpeechEngine?

    init(_ next: @escaping () -> ScriptedSpeechEngine) { self.next = next }

    func make() -> ScriptedSpeechEngine {
        let made = next()
        current = made
        return made
    }
}

/// What a field holds, which the assistant reads and writes through closures, as a view's does.
@MainActor
private final class ScriptedField {
    var text: String
    init(_ text: String) { self.text = text }
}

/// `--whisper-dictation-check`: dictation rewritten by Whisper, through the real `TextAssistant`, the
/// real server and the real rules, with a file standing in for the voice. It checks that the words are
/// replaced when the field is as dictation left it, and are not when the person typed, when another
/// dictation began, when the setting is off or when the field cannot be read back. Needs the bundled
/// app (the assistant asks for the microphone), and whisper-server and a model.
@MainActor
enum WhisperDictationCheck {
    private struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private final class Run {
        var failures = 0

        func expect(_ condition: Bool, _ what: String, detail: @autoclosure () -> String = "") {
            if !condition { failures += 1 }
            print("\(condition ? "PASS" : "FAIL")  \(what)\(condition ? "" : "  (\(detail()))")")
            fflush(stdout)
        }
    }

    static func run(file: URL, apple: String, expecting term: String) async throws {
        guard AppBundle.isBundled else { throw DictationError.needsBundledApp }
        DispatchQueue.global().asyncAfter(deadline: .now() + 300) {
            FileHandle.standardError.write(Data("TIMEOUT: the check did not finish in 300 s\n".utf8))
            _exit(2)
        }
        let suite = "taskbar.whisper-dictation.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        settings.dictationLocaleIdentifier = "pt-BR"
        // The server stays up a minute after a dictation in the app. The check shortens that, which is
        // the only difference, so that a case that must end with the server gone takes seconds.
        let linger: TimeInterval = 4
        let refinement = SpeechRefinementModel(
            settings: settings, paths: AppPaths.live(), service: WhisperService(dictationLinger: linger)
        )
        guard refinement.availability.isReady else {
            throw Failure(errorDescription: refinement.availability.missingText ?? "Whisper is not ready.")
        }
        defer { refinement.shutdown() }

        let assistant = TextAssistant(settings: settings, appState: AppState())
        assistant.speechRefinement = refinement
        let samples = try PCM16.samples(ofFileAt: file)
        print(String(format: "audio: %.1f s from %@; Apple's words: \"%@\"", Double(samples.count) / 16_000, file.lastPathComponent, apple))
        let engines = ScriptedEngines { ScriptedSpeechEngine(samples: samples, appleWords: apple) }
        assistant.makeEngine = { engines.make() }
        let run = Run()

        /// Dictates `apple` into `field` and stops. Returns once the assistant is done with it.
        func dictate(into field: ScriptedField, id: String, canRead: Bool = true) async throws {
            assistant.toggleDictation(
                targetID: id, text: field.text, insertionOffset: nil, read: canRead ? { field.text } : nil
            ) { field.text = $0 }
            try await waitUntil("listening") { assistant.dictationState == .listening }
            engines.current?.hear()
            try await Task.sleep(for: .milliseconds(100))
            assistant.stopDictation()
            try await waitUntil("the dictation to end") { assistant.dictationState == .idle }
        }

        // 1. Left alone, the field gets Whisper's words in place of Apple's.
        settings.improvesTextWithWhisper = true
        let first = ScriptedField("Nota:")
        let started = ContinuousClock.now
        try await dictate(into: first, id: "check-1")
        run.expect(first.text == "Nota: \(apple)", "Apple's words are in the field when the person stops", detail: first.text)
        try await waitUntil("improving to begin") { assistant.isImproving("check-1") }
        run.expect(true, "the field says it is improving")
        try await waitUntil("improving to finish") { !assistant.isImproving("check-1") }
        let took = ContinuousClock.now - started
        print(String(format: "      replaced %.2f s after the stop: \"%@\"", Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18, first.text))
        run.expect(first.text != "Nota: \(apple)" && first.text.hasPrefix("Nota: "), "left alone, the field takes Whisper's words", detail: first.text)
        run.expect(SpeechText.occurrences(of: term, in: first.text) > 0, "and they contain \"\(term)\"", detail: first.text)

        // 2. The person types while Whisper works: their field is theirs.
        let second = ScriptedField("")
        try await dictate(into: second, id: "check-2")
        try await waitUntil("improving to begin") { assistant.isImproving("check-2") }
        second.text += " e mais isto"
        let typed = second.text
        try await waitUntil("improving to finish") { !assistant.isImproving("check-2") }
        run.expect(second.text == typed, "a field the person typed in is left as it is", detail: second.text)

        // 3. Another dictation begins: the first is not rewritten under the person.
        let third = ScriptedField("")
        try await dictate(into: third, id: "check-3")
        try await waitUntil("improving to begin") { assistant.isImproving("check-3") }
        let other = ScriptedField("")
        assistant.toggleDictation(targetID: "check-3b", text: "", insertionOffset: nil, read: { other.text }) { other.text = $0 }
        try await waitUntil("improving to be cancelled") { !assistant.isImproving("check-3") }
        try await Task.sleep(for: .seconds(3))
        run.expect(third.text == apple, "a new dictation cancels the rewrite of the one before", detail: third.text)
        assistant.stopDictation()
        try await waitUntil("the second dictation to end") { assistant.dictationState == .idle }
        assistant.cancelPolish()

        // 4. The field cannot be read back: no way to know it is untouched, so nothing is replaced.
        let fourth = ScriptedField("")
        try await dictate(into: fourth, id: "check-4", canRead: false)
        try await Task.sleep(for: .seconds(2.5))
        run.expect(!assistant.isImproving("check-4") && fourth.text == apple, "a field that cannot be read is left as Apple wrote it", detail: fourth.text)

        // 5. The setting is off: nothing runs, nothing is kept.
        settings.improvesTextWithWhisper = false
        let fifth = ScriptedField("")
        try await dictate(into: fifth, id: "check-5")
        run.expect(!assistant.isImproving("check-5"), "with the setting off the field is not improving")
        try await Task.sleep(for: .seconds(2.5))
        run.expect(fifth.text == apple, "with the setting off the words stay Apple's", detail: fifth.text)

        // 6. The server is started when a dictation begins, so every way a dictation can end has to
        // let it stop, including the ones that never send Whisper anything. Each case below must end
        // with the process gone about `linger` seconds after the dictation ended.
        settings.improvesTextWithWhisper = true
        func serverPID() async -> Int32? { await refinement.service.statistics().serverProcessIdentifier }
        func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }
        func expectServerStops(_ what: String) async throws {
            let endedAt = ContinuousClock.now
            var pid = await serverPID()
            while pid == nil, ContinuousClock.now < endedAt.advanced(by: .seconds(3)) {
                try await Task.sleep(for: .milliseconds(50))
                pid = await serverPID()
            }
            guard let pid else {
                run.expect(false, "\(what): the server was started for the dictation")
                return
            }
            run.expect(isAlive(pid), "\(what): the server is up when the dictation ends")
            let limit = endedAt.advanced(by: .seconds(linger + 6))
            while isAlive(pid), ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(100)) }
            let took = ContinuousClock.now - endedAt
            let seconds = Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18
            print(String(format: "      server pid %d gone %.1f s after the dictation ended (linger %.0f s)", pid, seconds, linger))
            run.expect(!isAlive(pid), "\(what): the server process is gone", detail: "still alive after \(seconds) s")
            run.expect(seconds >= linger - 1, "\(what): and it waited out the linger first", detail: "gone after \(seconds) s")
        }
        func waitForNoServer() async throws {
            let limit = ContinuousClock.now.advanced(by: .seconds(linger + 10))
            while await serverPID() != nil, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(100)) }
        }
        try await waitForNoServer()

        // 6a. The person types in the field while it is dictated into.
        let sixA = ScriptedField("")
        assistant.toggleDictation(targetID: "check-6a", text: "", insertionOffset: nil, read: { sixA.text }) { sixA.text = $0 }
        try await waitUntil("listening") { assistant.dictationState == .listening }
        engines.current?.hear()
        try await Task.sleep(for: .milliseconds(100))
        assistant.detachDictation(from: "check-6a")
        try await waitUntil("the dictation to end") { assistant.dictationState == .idle }
        try await expectServerStops("typing while dictating")
        try await waitForNoServer()

        // 6b. Nothing was said.
        engines.next = { ScriptedSpeechEngine(samples: [], appleWords: "") }
        try await dictate(into: ScriptedField(""), id: "check-6b")
        try await expectServerStops("an empty dictation")
        try await waitForNoServer()

        // 6c. Less than 0.6 s of audio.
        engines.next = { ScriptedSpeechEngine(samples: Array(samples.prefix(4_800)), appleWords: apple) }
        try await dictate(into: ScriptedField(""), id: "check-6c")
        try await expectServerStops("a dictation under 0.6 s")
        try await waitForNoServer()

        // 6d. Longer than the ten minutes dictation keeps: the recorder hands back nothing.
        engines.next = { ScriptedSpeechEngine(samples: [], appleWords: apple) }
        try await dictate(into: ScriptedField(""), id: "check-6d")
        try await expectServerStops("a dictation past the ten-minute limit")
        try await waitForNoServer()

        // 6e. The recogniser fails to start after the server was warmed.
        engines.next = { ScriptedSpeechEngine(samples: samples, appleWords: apple, failsToStart: true) }
        assistant.toggleDictation(targetID: "check-6e", text: "", insertionOffset: nil, read: { "" }) { _ in }
        try await waitUntil("the failed dictation to end") { assistant.dictationState == .idle }
        try await expectServerStops("a recogniser that fails to start")
        try await waitForNoServer()

        // 6f. And one that does send a request still lets the server go afterwards.
        engines.next = { ScriptedSpeechEngine(samples: samples, appleWords: apple) }
        let sixF = ScriptedField("")
        try await dictate(into: sixF, id: "check-6f")
        try await waitUntil("improving to begin") { assistant.isImproving("check-6f") }
        try await waitUntil("improving to finish") { !assistant.isImproving("check-6f") }
        try await expectServerStops("a dictation that was sent to Whisper")

        print(run.failures == 0 ? "OK" : "FAILED: \(run.failures) check(s)")
        if run.failures > 0 { throw Failure(errorDescription: "--whisper-dictation-check found \(run.failures) problem(s)") }
    }

    private static func waitUntil(_ what: String, timeout: TimeInterval = 30, _ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw Failure(errorDescription: "timed out waiting for \(what)")
    }
}
