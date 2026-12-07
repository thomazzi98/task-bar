import Foundation
import TaskBarCore

/// `--meeting-simulate`: the whole meeting pipeline from audio files, with no microphone and no
/// window. It runs the real `MeetingSession`, so what it prints is what the app would do.
enum MeetingSimulateCommand: Sendable {
    case run(MeetingSimulateOptions)
    /// A flag that is ours but was given wrong, reported instead of falling through to the GUI.
    case usageError(String)

    static let flag = "--meeting-simulate"

    static func parse(options: [String]) -> MeetingSimulateCommand {
        func value(_ flag: String) -> String? {
            guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1) else { return nil }
            return options[index + 1]
        }
        func language(_ flag: String) throws -> MeetingLanguage? {
            guard let text = value(flag) else { return nil }
            guard let language = MeetingLanguage(rawValue: text) else {
                throw MeetingSimulateError("\(flag) takes pt-BR or en-US, not \"\(text)\".")
            }
            return language
        }

        do {
            guard let me = value("--me"), !me.hasPrefix("--") else {
                throw MeetingSimulateError("--meeting-simulate needs --me <audio-file>.")
            }
            let spoken = try language("--language") ?? .englishUS
            let asks = try options.indices.compactMap { index -> ScheduledAsk? in
                guard options[index] == "--ask-at", options.indices.contains(index + 1) else { return nil }
                return try ScheduledAsk(parsing: options[index + 1])
            }
            return .run(MeetingSimulateOptions(
                me: URL(fileURLWithPath: me),
                them: value("--them").map { URL(fileURLWithPath: $0) },
                language: spoken,
                themLanguage: try language("--them-language") ?? spoken,
                asks: asks,
                summarizes: !options.contains("--no-summary"),
                autoAnswers: options.contains("--auto-answer"),
                skipSummaryAfter: try value("--skip-summary-after").map { text in
                    guard let seconds = Double(text), seconds >= 0 else {
                        throw MeetingSimulateError("--skip-summary-after takes a number of seconds, not \"\(text)\".")
                    }
                    return seconds
                },
                continues: value("--continue").map { URL(fileURLWithPath: $0, isDirectory: true) },
                then: value("--then-me").map { me in
                    NextMeeting(me: URL(fileURLWithPath: me), them: value("--then-them").map { URL(fileURLWithPath: $0) })
                },
                model: try DeveloperModelFlag.parse(value("--model"), default: .liveDefault),
                summaryModel: try DeveloperModelFlag.parse(value("--summary-model"), default: .summaryDefault),
                out: value("--out").map { URL(fileURLWithPath: $0, isDirectory: true) },
                whisper: options.contains("--whisper"),
                glossary: value("--glossary") ?? "",
                expectedTerms: (value("--expect") ?? "").split(separator: ",").map {
                    $0.trimmingCharacters(in: .whitespaces)
                }.filter { !$0.isEmpty }
            ))
        } catch let problem as MeetingSimulateError {
            return .usageError(problem.message)
        } catch {
            return .usageError(error.localizedDescription)
        }
    }
}

struct MeetingSimulateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Something done to the meeting at a number of seconds into the recording: `--ask-at 12:answer`,
/// `--ask-at 40:model=sonnet` to change the model, as the panel's Model menu does, or
/// `--ask-at 8:pause` and `--ask-at 8.5:resume`, pressed one after the other like a person would.
struct ScheduledAsk: Sendable {
    enum Step: Sendable {
        case ask(MeetingAction)
        case switchModel(MeetingModelChoice)
        case setPaused(Bool)
    }

    var at: TimeInterval
    var step: Step

    /// What the step is called in the output.
    var identifier: String {
        switch step {
        case .ask(let action): action.identifier
        case .switchModel(let choice): "model=\(choice.storedValue)"
        case .setPaused(let paused): paused ? "pause" : "resume"
        }
    }

    init(parsing text: String) throws {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let at = Double(parts[0]), at >= 0 else {
            throw MeetingSimulateError("--ask-at takes <seconds>:<action>, such as 12:answer, not \"\(text)\".")
        }
        self.at = at
        switch parts[1] {
        case "answer": step = .ask(.answerLastQuestion)
        case "say": step = .ask(.whatToSayNow)
        case "recap": step = .ask(.recap(minutes: nil))
        case "explain": step = .ask(.explain)
        case "actions": step = .ask(.actionItemsSoFar)
        case "pause": step = .setPaused(true)
        case "resume": step = .setPaused(false)
        case let other where other.hasPrefix("question="):
            let question = String(other.dropFirst("question=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !question.isEmpty else { throw MeetingSimulateError("--ask-at \(parts[0]):question= needs the question after the equals sign.") }
            step = .ask(.question(question))
        case let other where other.hasPrefix("model="):
            let name = String(other.dropFirst("model=".count))
            guard let choice = MeetingModelChoice.parse(name) else {
                throw MeetingSimulateError("--ask-at \(parts[0]):model= takes a model name or default, not \"\(name)\".")
            }
            step = .switchModel(choice)
        default:
            throw MeetingSimulateError(
                "--ask-at knows answer, say, recap, explain, actions, pause, resume, question=<text> and model=<name>|default, not \"\(parts[1])\"."
            )
        }
    }
}

/// A second meeting started right after the first is stopped, for `--then-me`.
struct NextMeeting: Sendable {
    var me: URL
    var them: URL?
}

struct MeetingSimulateOptions: Sendable {
    var me: URL
    var them: URL?
    var language: MeetingLanguage
    var themLanguage: MeetingLanguage
    var asks: [ScheduledAsk]
    var summarizes: Bool
    /// The meeting starts with "Answer questions automatically" on, as the setting or a preset
    /// would make it, and the report says which questions it answered and how fast.
    var autoAnswers: Bool
    /// Presses "Skip summary" this many seconds after the summary starts, to check that the turn
    /// stops, the process ends and the meeting is saved as it is.
    var skipSummaryAfter: TimeInterval?
    /// The folder of an earlier meeting this one continues, as a new meeting started from "Continue
    /// in a new meeting" would.
    var continues: URL?
    /// Runs the whole of it through the app's own view model, and starts this meeting the moment the
    /// first is stopped, while its summary is still being written.
    var then: NextMeeting?
    /// The model that answers during the meeting.
    var model: MeetingModelChoice
    /// The model for the summary.
    var summaryModel: MeetingModelChoice
    var out: URL?
    /// Whisper rewrites each finished segment, as the setting would make it, and the report says
    /// what it did. Needs whisper-server and a model (`TASKBAR_WHISPER_SERVER`, `TASKBAR_WHISPER_MODEL`).
    var whisper = false
    /// The glossary of a preset, for the second pass's prompt.
    var glossary = ""
    /// Terms the audio is known to contain, which each recogniser's text is counted against.
    var expectedTerms: [String] = []
}

/// Runs the simulation and prints what happened: the folder, each answer with its first-token
/// latency, the summary, its action items, the tokens spent and the command that resumes the
/// conversation. Progress goes to standard error; the report to standard output. It fails (exit
/// code 1) when anything the app would have shown as a problem happened.
@MainActor
enum MeetingSimulateReports {
    /// How long an answer may take after the audio has ended, in the developer command only.
    private static let answerPatience: Duration = .seconds(150)

    static func run(_ command: MeetingSimulateCommand) async throws {
        switch command {
        case .usageError(let message): throw MeetingSimulateError(message)
        case .run(let options): try await simulate(options)
        }
    }

    private static func simulate(_ options: MeetingSimulateOptions) async throws {
        guard #available(macOS 26.0, *) else { throw MeetingSimulateError("Meetings need macOS 26 or later.") }
        for file in [options.me] + (options.them.map { [$0] } ?? []) where !FileManager.default.isReadableFile(atPath: file.path) {
            throw MeetingSimulateError("cannot read \(file.path)")
        }

        if options.then != nil { return try await simulateBackToBack(options) }
        let root = options.out ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("taskbar-simulated-meetings-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let live = AppPaths.live()
        let refiner = options.whisper ? try WhisperDeveloper.refiner() : nil
        let environment = MeetingSessionEnvironment(
            store: MeetingStore(root: root),
            claudeProjectsDirectory: live.claudeProjectsDirectory,
            claudeSessionsDirectory: live.claudeSessionsDirectory,
            claudeExecutable: ClaudeCLILocator.locate(),
            liveModel: options.model,
            summaryModel: options.summaryModel,
            speechRefiner: refiner
        )
        var continuation: MeetingContinuationSource?
        if let folder = options.continues {
            let previous = MeetingFolder(url: folder)
            guard let meeting = MeetingStore(root: folder.deletingLastPathComponent()).load(previous) else {
                throw MeetingSimulateError("--continue needs a meeting folder, and \(folder.path) is not one.")
            }
            continuation = MeetingContinuationSource(folder: previous, meeting: meeting)
            note("continuing: \(meeting.displayTitle)")
        }
        let session = try MeetingSession(
            request: MeetingSessionRequest(
                title: continuation.map { MeetingContinuation.title(continuing: $0.meeting.title) } ?? "Simulated meeting",
                spokenLanguage: options.language,
                answerLanguage: options.language,
                themLanguage: options.them == nil ? nil : options.themLanguage,
                preset: options.glossary.isEmpty ? nil : MeetingPreset(name: "Simulated", glossary: options.glossary),
                continuation: continuation,
                answersAutomatically: options.autoAnswers
            ),
            environment: environment,
            me: FileAudioSource(url: options.me, realtime: true),
            them: options.them.map { FileAudioSource(url: $0, realtime: true) }
        )
        note("folder: \(session.folder.url.path)")

        let started = ContinuousClock.now
        try await session.start()
        let usage = refiner == nil ? nil : WhisperUsageSampler(service: refiner?.service)
        usage?.start()
        note("recording started (claude: \(environment.claudeExecutable?.path ?? "not found"))")
        let answeredAutomatically = session.answersAutomatically
        if options.autoAnswers { note(answeredAutomatically ? "answering questions automatically" : "automatic answers could not be switched on") }

        // Asks are fired at meeting times, like a person pressing the keys.
        let script = Task { () -> [ScheduledAsk] in
            var skipped: [ScheduledAsk] = []
            for ask in options.asks.sorted(by: { $0.at < $1.at }) {
                try? await Task.sleep(until: started.advanced(by: .seconds(ask.at)), clock: .continuous)
                guard !Task.isCancelled else {
                    skipped.append(ask)
                    continue
                }
                switch ask.step {
                case .ask(let action):
                    note("asking at \(Int(ask.at)) s: \(action.identifier)")
                    session.ask(action)
                case .switchModel(let choice):
                    note("switching the model at \(Int(ask.at)) s: \(choice.title)")
                    await session.switchModel(to: choice)
                case .setPaused(let paused):
                    // Not awaited: a person presses Pause and then Resume without waiting for the
                    // recorder to finish pausing, and that is what this has to exercise.
                    note(String(format: "%@ at %.1f s", paused ? "pausing" : "resuming", ask.at))
                    Task {
                        let isPaused = await session.setPaused(paused)
                        note("\(paused ? "pause" : "resume") request settled: the recorder is \(isPaused ? "paused" : "recording")")
                    }
                }
            }
            return skipped
        }

        await session.recorder.waitUntilSourcesFinish()
        script.cancel()
        let skipped = await script.value
        note("the audio ended; waiting for answers still being written")
        let deadline = ContinuousClock.now.advanced(by: answerPatience)
        while session.isAnswering, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }

        await usage?.sampleNow()
        let stopStarted = ContinuousClock.now
        let end = await session.endRecording()
        let stopSeconds = Double((ContinuousClock.now - stopStarted).components.seconds)
            + Double((ContinuousClock.now - stopStarted).components.attoseconds) / 1e18
        note(String(format: "recording ended after %.1f s, %d words", end.duration, end.wordCount))
        let finalState = await session.recorder.transcriptState()
        let conversation = TranscriptAssembler.turns(from: finalState.filtered)
        if let refinement = await session.recorder.refinementReport() {
            RefinementReporting.print(
                refinement, filtered: finalState.filtered, expectedTerms: options.expectedTerms, usage: usage?.finish(),
                stopSeconds: stopSeconds
            )
        }
        guard end.verdict.hasTranscript else {
            if end.verdict == .discard {
                await session.discard()
                throw MeetingSimulateError(String(
                    format: "the meeting was discarded, as the app would: it lasted %.1f s with %d words, and a recording under %.0f s with fewer than %d words, no answers and no screenshots is not kept.",
                    end.duration, end.wordCount, RecordingVerdict.minimumDuration, RecordingVerdict.minimumWordCount
                ))
            }
            await session.finish()
            throw MeetingSimulateError(String(
                format: "nothing was transcribed in %.1f s. The app would keep the meeting, without a summary.", end.duration
            ))
        }

        // As in the app: the meeting is saved first, and the summary is a job on the saved meeting.
        // Only here does the command wait for it, because it has to print it.
        await session.finish()
        var result: Result<MeetingSession.SummaryResult, Error>?
        if options.summarizes {
            if end.verdict.isWorthSummarizing == false {
                note("the app would not summarise a recording this short; the command does, to show the summary")
            }
            note("writing the summary")
            let job = Task { try await MeetingSession.summarize(folder: session.folder, environment: environment) { _ in } }
            let skipper = options.skipSummaryAfter.map { delay in
                Task {
                    try? await Task.sleep(for: .seconds(delay))
                    note(String(format: "pressing Skip summary after %.1f s", delay))
                    job.cancel()
                }
            }
            result = await Task { await job.result }.value
            skipper?.cancel()
        } else {
            note("summary skipped")
        }
        try report(
            session, options: options, skipped: skipped, summary: result, conversation: conversation,
            automaticAnswersWereOn: answeredAutomatically
        )
    }

    // MARK: Back to back

    /// Two meetings in a row through the app's own view model: the first is stopped, which saves it
    /// and starts its summary as a job, and the second is started at once, from the Done state, while
    /// that summary is being written. Both must end with a summary of their own.
    private static func simulateBackToBack(_ options: MeetingSimulateOptions) async throws {
        guard let next = options.then else { return }
        let root = options.out ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("taskbar-simulated-meetings-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let live = AppPaths.live()
        let suite = "taskbar.simulate.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        settings.meetingsFolderPath = root.path
        settings.meetingLiveModel = options.model
        settings.meetingSummaryModel = options.summaryModel
        settings.summarizesOnStop = true
        let paths = AppPaths(
            supportDirectory: root.appendingPathComponent("support", isDirectory: true), claudeDirectory: live.claudeDirectory
        )
        let meetings = MeetingsViewModel(settings: settings, paths: paths, appState: AppState())

        func sources(me: URL, them: URL?) -> MeetingCapture {
            MeetingCapture(
                requestMicrophone: { true },
                makeSources: { (FileAudioSource(url: me, realtime: true), them.map { FileAudioSource(url: $0, realtime: true) }) }
            )
        }
        func wait(_ what: String, timeout: Duration = .seconds(90), until condition: @MainActor () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: timeout)
            while !condition() {
                guard ContinuousClock.now < deadline else { throw MeetingSimulateError("timed out waiting for \(what)") }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        func record(_ title: String, capture: MeetingCapture) async throws -> MeetingEntry {
            meetings.capture = capture
            meetings.draft.title = title
            meetings.draft.language = options.language
            meetings.startRecording()
            try await wait("\(title) to start recording") { meetings.phase == .recording || meetings.phase == .idle }
            guard meetings.phase == .recording, let session = meetings.session else {
                throw MeetingSimulateError("\(title) did not start: \(meetings.startProblem?.message ?? "no reason given")")
            }
            note("\(title): recording")
            await session.recorder.waitUntilSourcesFinish()
            meetings.stopRecording()
            try await wait("\(title) to be saved") { meetings.phase == .done && !meetings.isFinalizing }
            guard let entry = meetings.finishedEntry else { throw MeetingSimulateError("\(title) was not kept") }
            note("\(title): stopped, phase is \(meetings.phase), summary being written: \(meetings.isSummarizing(entry))")
            return entry
        }

        let first = try await record("Back to back A", capture: sources(me: options.me, them: options.them))
        let summaryWasRunning = meetings.isSummarizing(first)
        note("starting the second meeting at once, from the Done card (can start: \(meetings.phase.canStart))")
        let second = try await record("Back to back B", capture: sources(me: next.me, them: next.them))
        note("both stopped; waiting for the summaries")
        try await wait("both summaries", timeout: .seconds(300)) {
            !meetings.isSummarizing(first) && !meetings.isSummarizing(second)
        }
        meetings.refreshHistory()
        try await Task.sleep(for: .seconds(1))

        var problems: [String] = []
        if !summaryWasRunning { problems.append("the first summary was not being written when the second meeting started") }
        var sessionIDs: [String] = []
        for entry in [first, second] {
            let store = MeetingStore(root: root)
            guard let meeting = store.load(entry.folder) else {
                problems.append("\(entry.id) could not be read back")
                continue
            }
            sessionIDs.append(meeting.agent.sessionID ?? "")
            let summary = (try? String(contentsOf: entry.folder.summaryFile, encoding: .utf8)) ?? ""
            print("== \(meeting.title) ==")
            print("folder: \(entry.folder.url.path)")
            print("state: \(meeting.state.rawValue), words \(meeting.transcript.words), session \(meeting.agent.sessionID ?? "none")")
            print(summary.isEmpty ? "(no summary)" : summary.trimmingCharacters(in: .newlines))
            print("")
            if meeting.state != .summarized || summary.isEmpty {
                problems.append("\(meeting.title) did not end with a summary (state \(meeting.state.rawValue)\(meetings.summaryFailures[entry.id].map { ": \($0)" } ?? ""))")
            }
        }
        if Set(sessionIDs).count != 2 { problems.append("the two meetings did not have sessions of their own") }
        if !problems.isEmpty { throw MeetingSimulateError("\(problems.count) problem(s): " + problems.joined(separator: "; ")) }
        note("both meetings ended with a summary of their own")
    }

    // MARK: Report

    private static func report(
        _ session: MeetingSession,
        options: MeetingSimulateOptions,
        skipped: [ScheduledAsk],
        summary: Result<MeetingSession.SummaryResult, Error>?,
        conversation: [SpeakerTurn],
        automaticAnswersWereOn: Bool
    ) throws {
        var problems: [String] = []
        if options.autoAnswers, !automaticAnswersWereOn { problems.append("--auto-answer could not be switched on: the meeting has no assistant") }
        for ask in skipped {
            problems.append("the step at \(Int(ask.at)) s (\(ask.identifier)) never ran: the audio ended first")
        }

        print("meeting folder: \(session.folder.url.path)")
        print("")
        print("== Transcript ==")
        let transcript = (try? String(contentsOf: session.folder.transcriptFile, encoding: .utf8)) ?? ""
        print(transcript.isEmpty ? "(none)" : transcript.trimmingCharacters(in: .newlines))

        print("")
        print("== Answers (\(session.cards.count)) ==")
        for card in session.cards {
            print("[\(TranscriptMarkdown.timecode(card.askedAt))] \(card.heading) (\(card.action.identifier)): \(describe(card))")
            switch card.state {
            case .failed(let message): problems.append("\(card.action.identifier) failed: \(message)")
            case .interrupted: problems.append("\(card.action.identifier) was interrupted")
            case .thinking, .streaming: problems.append("\(card.action.identifier) never finished")
            case .done: break
            }
            print(card.text.isEmpty ? "(no text)" : card.text)
            print("")
        }

        if options.autoAnswers { problems += automaticAnswersReport(session, conversation: conversation) }

        if options.summarizes {
            var actionItems: [MeetingActionItem] = []
            switch summary {
            case .success(let result):
                print("== Summary (\(describe(usage: result.usage, latency: result.firstTokenLatency))) ==")
                print(result.text)
                actionItems = result.actionItems
            case .failure(let error):
                if options.skipSummaryAfter != nil, error is CancellationError || (error as? ClaudeSessionError) == .interrupted {
                    print("== Summary ==")
                    print("(skipped, as asked: the meeting is saved without a summary)")
                } else {
                    let message = MeetingSession.message(for: error)
                    problems.append("the summary failed: \(message)")
                    print("== Summary ==")
                    print("(failed: \(message))")
                }
            case nil:
                problems.append("the summary did not run")
            }
            print("")
            print("== Action items (\(actionItems.count)) ==")
            for item in actionItems {
                let owner = item.owner.map { "**\($0)**: " } ?? ""
                let due = item.due.map { " (due: \($0))" } ?? ""
                let time = item.time.map { " [\($0)]" } ?? ""
                print("- [ ] \(owner)\(item.title)\(due)\(time)\(item.isMine ? "  <- mine" : "")")
            }
            print("")
        }

        if let reason = session.agentStatus.unavailableMessage { problems.append("the assistant was unavailable: \(reason)") }

        let usage = session.meeting.usage
        print("== Usage ==")
        print("tokens: input \(usage.inputTokens), output \(usage.outputTokens), cache read \(usage.cacheReadTokens), cache write \(usage.cacheWriteTokens), cost $\(String(format: "%.4f", usage.costUSD))")
        let agent = session.meeting.agent
        print("model: \(agent.reportedModel ?? "not reported by the CLI"), CLI \(agent.cliVersion ?? "unknown")")
        print("models chosen: live started with \(options.model.title), now \(session.model.title); summary \(options.summaryModel.title)")
        print("state: \(session.meeting.state.rawValue), transcript \(session.meeting.transcript.segments) segments, \(session.meeting.transcript.words) words")
        print("")
        print("== Files ==")
        for path in listing(of: session.folder.url) { print(path) }
        print("")
        if let command = session.resumeCommand {
            print("== Resume ==")
            print(command)
        }

        if !problems.isEmpty {
            throw MeetingSimulateError("\(problems.count) problem(s): " + problems.joined(separator: "; "))
        }
    }

    /// Every question the other side asked, what the trigger did with it and how long the answer took:
    /// the delay from the end of the question (the last word the recogniser put in its turn) to the
    /// first word of the answer. Returns what is wrong, if anything.
    private static func automaticAnswersReport(_ session: MeetingSession, conversation: [SpeakerTurn]) -> [String] {
        print("== Questions from the other side (answered automatically) ==")
        var problems: [String] = []
        if session.autoAnswerEvents.isEmpty { print("(the trigger decided nothing)") }
        let automaticCards = session.cards.filter(\.isAutomatic)
        var delays: [TimeInterval] = []
        for turn in conversation where turn.speaker == .them && QuestionCue.isQuestion(turn.text) {
            let quoted = "\"" + (AskedQuestion.excerpt(turn.text) ?? "") + "\""
            let events = session.autoAnswerEvents.filter { $0.question.turnID == turn.id }
            if events.isEmpty {
                let why = AutoAnswerCue.question(in: turn.text) == nil
                    ? "a greeting, a check or a tag: not worth an answer"
                    : "nothing was decided (the call ended first)"
                print(String(format: "[%@] not answered: %@, %@", TranscriptMarkdown.timecode(turn.end), quoted, why))
                continue
            }
            for event in events {
                let decided = String(format: "decided at %.1f s, %.1f s after it ended", event.at, event.at - event.question.endedAt)
                switch event.outcome {
                case .skipped(let reason):
                    print(String(format: "[%@] skipped (%@): %@, %@", TranscriptMarkdown.timecode(turn.end), reason.rawValue, quoted, decided))
                case .fired:
                    guard let card = automaticCards.min(by: { abs($0.askedAt - event.at) < abs($1.askedAt - event.at) }),
                          abs(card.askedAt - event.at) < 1 else {
                        problems.append("a question was answered automatically but no card was made")
                        continue
                    }
                    let firstWord = card.firstTokenLatency.map { card.askedAt + $0 }
                    var line = String(format: "[%@] answered: %@, %@", TranscriptMarkdown.timecode(turn.end), quoted, decided)
                    if let firstWord {
                        let delay = firstWord - event.question.endedAt
                        delays.append(delay)
                        line += String(format: "; the first word came at %.1f s, %.1f s after the question ended (first token %.2f s)",
                                       firstWord, delay, card.firstTokenLatency ?? 0)
                    } else {
                        line += "; no first token was reported"
                    }
                    print(line)
                }
            }
        }
        if !delays.isEmpty {
            print(String(format: "from the end of the question to the first word of the answer: %@ (mean %.1f s)",
                         delays.map { String(format: "%.1f s", $0) }.joined(separator: ", "), delays.reduce(0, +) / Double(delays.count)))
        }
        print("")
        return problems
    }

    private static func describe(_ card: AnswerCard) -> String {
        let model = card.model.map { "model \($0), " } ?? ""
        return model + describe(usage: card.usage, latency: card.firstTokenLatency, duration: card.duration, state: card.state)
    }

    private static func describe(
        usage: ClaudeTurnUsage?,
        latency: TimeInterval?,
        duration: TimeInterval? = nil,
        state: AnswerCard.State = .done
    ) -> String {
        var parts: [String] = []
        if state != .done { parts.append("\(state)") }
        parts.append("first token " + (latency.map { String(format: "%.2f s", $0) } ?? "n/a"))
        if let duration { parts.append(String(format: "total %.2f s", duration)) }
        if let usage { parts.append("\(usage.inputTokens) in / \(usage.outputTokens) out tokens") }
        return parts.joined(separator: ", ")
    }

    /// The meeting folder's files, relative to it, without the Claude session backup's contents.
    private static func listing(of folder: URL) -> [String] {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [])
        var paths: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            paths.append(String(url.path.dropFirst(folder.path.count + 1)))
        }
        return paths.sorted()
    }

    private static func note(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}
