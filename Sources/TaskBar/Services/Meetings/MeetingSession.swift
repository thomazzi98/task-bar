import Foundation
import Observation
import TaskBarCore

/// An earlier meeting on disk that a new one continues.
struct MeetingContinuationSource: Sendable {
    var folder: MeetingFolder
    var meeting: Meeting
}

/// What the user decided for one meeting, resolved from the Ready card or the Meetings tab.
struct MeetingSessionRequest: Sendable {
    var title: String
    var startedAt = Date()
    var spokenLanguage: MeetingLanguage
    var answerLanguage: MeetingLanguage
    /// What the other side speaks, when it differs. Only the developer commands set it: the app has
    /// one language per meeting.
    var themLanguage: MeetingLanguage?
    var otherParty = ""
    var preset: MeetingPreset?
    /// Free text from the setup form, added to the preset's instructions.
    var extraContext = ""
    /// Free text from the setup form about how answers should look, added to the preset's own.
    var extraAnswerStyle = ""
    /// Files to copy into the meeting's `context/` folder: the preset's first, then the user's.
    var files: [URL] = []
    /// Names of files that were meant to be attached and could not even be found or read when the
    /// request was made (a preset's file that has gone missing). Reported with the copy failures.
    var unreadableFiles: [String] = []
    var calendarEvent: MeetingCalendarEvent?
    /// The earlier meeting this one carries on from: its summary and transcript are copied into
    /// the new folder when the meeting starts.
    var continuation: MeetingContinuationSource?
    /// The model that answers during this meeting. Nil takes the environment's default.
    var model: MeetingModelChoice?
    /// The model for the summary and for questions after the meeting. Nil takes the environment's.
    var summaryModel: MeetingModelChoice?
    /// The meeting starts with "Answer questions automatically" on (the setting, or the preset).
    var answersAutomatically = false
}

/// The engine of one live meeting: the only place where the recorder and the assistant meet.
///
/// It owns the meeting's folder and its `meeting.json`, runs the recorder, keeps the long-lived
/// Claude process answering questions, and at the end writes the summary. Everything that can go
/// wrong with the assistant (Claude Code missing, signed out, a dead process) is recorded as a
/// status and never stops the recording.
///
/// It is a main-actor class because everything it publishes is read by views, and every mutation
/// of an answer card happens in one place. The heavy work (audio, speech recognition, the Claude
/// process) lives in the recorder and agent actors, which it only awaits.
@MainActor
@Observable
final class MeetingSession {
    enum AgentStatus: Equatable {
        case starting
        case ready
        /// Why questions cannot be answered, in words for the user.
        case unavailable(String)
    }

    struct RecordingEnd: Equatable {
        /// Whether the meeting is worth keeping, and whether there is a transcript to summarise.
        var verdict: RecordingVerdict
        var duration: TimeInterval
        var wordCount: Int
    }

    static let notSignedInMessage = "Claude Code is not signed in. Run `claude` in a terminal and sign in."
    static let claudeMissingMessage = "Claude Code is not installed on this Mac. The meeting is still transcribed."

    let folder: MeetingFolder
    let names: SpeakerNames
    private(set) var meeting: Meeting
    /// Every request of this meeting, oldest first. The one in flight is last.
    private(set) var cards: [AnswerCard] = []
    private(set) var agentStatus: AgentStatus
    private(set) var hasEnded = false
    /// Why some of the files the person attached are not in the meeting, in words for them. Nil
    /// when all of them were added.
    private(set) var attachmentNotice: String?
    /// The model the assistant answers with now, which is also what `meeting.agent.model` says. The
    /// summary and later questions use `meeting.agent.summaryModel` instead.
    private(set) var model: MeetingModelChoice

    @ObservationIgnored let recorder: any MeetingRecording
    @ObservationIgnored private let environment: MeetingSessionEnvironment
    @ObservationIgnored private let request: MeetingSessionRequest
    @ObservationIgnored private var agent: MeetingAgent?
    @ObservationIgnored private var liveSession: ClaudeStreamSession?
    @ObservationIgnored private var warmUpTask: Task<Void, Never>?
    /// Counts the agents this session has started. A warm-up reports back only while its agent is
    /// still the current one, so one that was replaced cannot overwrite the new agent's status.
    @ObservationIgnored private var agentGeneration = 0
    @ObservationIgnored private var activeAsk: ActiveAsk?
    /// What the next request tells the assistant about a change of language, until one that
    /// carried it is acknowledged.
    @ObservationIgnored private var pendingLanguageNote: String?
    /// What stopped or started being transcribed since a request last carried it, oldest first.
    /// The transcript cannot show a gap, so the next request says so, as it does for a language.
    @ObservationIgnored private var pendingGaps: [RecordingGap] = []
    /// What the gaps above were last told about, so a change is only noted when it is one.
    @ObservationIgnored private var gapIsPaused = false
    @ObservationIgnored private var gapMicrophoneIsOff = false
    /// Notes in the transcript that are being written, which stopping waits for.
    @ObservationIgnored private var pendingNotes: [Task<Void, Never>] = []
    /// Stopping has begun: the recorder is being wound down and the transcript is about to be final, so a
    /// note added now would be dropped by it.
    @ObservationIgnored private var isEnding = false
    /// Screen recordings that finished after stopping began and before the meeting was saved, which are
    /// added to the saved meeting as soon as it is, like the ones that finish later still.
    @ObservationIgnored private var recordingsToAddWhenSaved: [MeetingScreenRecording] = []
    /// Called when a request ends in an answer or a failure, so the interface can tell the person
    /// when the panel is not on screen.
    @ObservationIgnored var onAnswerFinished: (@MainActor (AnswerCard) -> Void)?
    /// The assistant answers the other side's questions by itself in this meeting. Read by the
    /// panel, so it is observed; changed through `setAnswersAutomatically(_:)`.
    var answersAutomatically = false
    /// The trigger that watches the conversation while the switch above is on
    /// (`MeetingSession+AutoAnswer.swift`), and what it decided about each question.
    @ObservationIgnored var autoAnswerDriver: AutoAnswerDriver?
    @ObservationIgnored var autoAnswerEvents: [AutoAnswerEvent] = []
    /// The person is typing a question of their own, or has the Ask field focused.
    @ObservationIgnored var userIsTyping = false
    /// A request is being got ready that is not a card yet (the screen being captured for one).
    @ObservationIgnored var isPreparingRequest = false
    /// Called with the new card when the assistant started an answer by itself.
    @ObservationIgnored var onAutomaticAnswer: (@MainActor (UUID) -> Void)?
    /// The recorder is running. Until then a quit has nothing to keep: the folder is empty.
    @ObservationIgnored private var hasStarted = false
    /// The person cancelled while the meeting was getting ready; `start()` unwinds when it can.
    @ObservationIgnored private var isStartCancelled = false
    @ObservationIgnored private var recording: Task<Void, any Error>?

    var resumeCommand: String? {
        meeting.agent.sessionID.map {
            ClaudeStreamSession.Configuration.resumeCommand(workingDirectory: folder.url, sessionID: $0)
        }
    }

    /// Creates the meeting's folder and everything static in it. Nothing records until `start()`.
    ///
    /// - Parameters:
    ///   - me: The microphone, or a file in the developer commands.
    ///   - them: The Mac's audio output. Nil records only the user's side.
    init(
        request: MeetingSessionRequest,
        environment: MeetingSessionEnvironment,
        me: (any AudioSource)?,
        them: (any AudioSource)?
    ) throws {
        let sessionID = UUID().uuidString.lowercased()
        let title = request.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = request.model ?? environment.liveModel
        let summaryModel = request.summaryModel ?? environment.summaryModel
        let meeting = Meeting(
            title: title,
            createdAt: request.startedAt,
            startedAt: request.startedAt,
            state: .recording,
            spokenLanguage: request.spokenLanguage,
            answerLanguage: request.answerLanguage,
            otherPartyName: request.otherParty.isEmpty ? nil : request.otherParty,
            calendarEvent: request.calendarEvent,
            preset: request.preset.map { MeetingPresetReference(id: $0.id, name: $0.name) },
            continuesFrom: request.continuation.map { MeetingContinuation.reference(to: $0.meeting, folderName: $0.folder.name) },
            agent: MeetingAgentInfo(sessionID: sessionID, model: model.storedValue, summaryModel: summaryModel.storedValue)
        )
        let folder = try environment.store.createMeeting(meeting)

        // The folder exists from here on, so a failure must take it away again, or it would show up
        // in the history later as an interrupted meeting that never recorded anything. Attached
        // files are copied by `start()`, off the main actor, as they can be large.
        do {
            do {
                try MeetingFolderWriter.writePresetContext(request.preset, in: folder)
            } catch {
                // The meeting goes on without the copy of the preset's instructions, and says so
                // in the log, since nothing else would.
                Log.meeting.error("writing context/preset.md failed: \(Log.describe(error), privacy: .public)")
            }
            try MeetingFolderWriter.writeStaticFiles(
                for: meeting, in: folder, claudeExecutable: environment.claudeExecutable,
                claudeProjectsDirectory: environment.claudeProjectsDirectory, timeZone: environment.timeZone
            )
            try environment.store.save(meeting, in: folder)
        } catch {
            try? environment.store.delete(folder, claudeProjectsDirectory: nil)
            throw error
        }

        let names = SpeakerNames(me: "Me", them: request.otherParty.isEmpty ? "Them" : request.otherParty)
        var languages: [MeetingSpeaker: MeetingLanguage] = [.me: request.spokenLanguage]
        if them != nil { languages[.them] = request.themLanguage ?? request.spokenLanguage }
        guard let recorder = MeetingRecorderFactory.make(
            setup: MeetingRecorderSetup(
                folder: folder, id: meeting.id, title: title, startedAt: request.startedAt,
                languages: languages, names: names, timeZone: environment.timeZone,
                refiner: environment.speechRefiner, glossary: request.preset?.glossary ?? ""
            ),
            me: me,
            them: them
        ) else {
            // Nothing was recorded; do not leave an empty folder behind.
            try? environment.store.delete(folder, claudeProjectsDirectory: environment.claudeProjectsDirectory)
            throw MeetingSessionError.unavailable
        }

        self.folder = folder
        self.names = names
        self.meeting = meeting
        self.model = model
        self.recorder = recorder
        self.environment = environment
        self.request = request
        agentStatus = environment.claudeExecutable == nil ? .unavailable(Self.claudeMissingMessage) : .starting
    }

    // MARK: Starting

    /// Starts the recorder, and the assistant once the attached files are in the folder: the
    /// recorder can wait on a speech model or a system prompt, and neither it nor the assistant's
    /// first reply should wait behind a large copy, which is why the copy runs beside it and off
    /// the main actor. A recorder that cannot start removes the meeting again, and so does a
    /// `cancelStart()`, which makes this throw `CancellationError`.
    func start() async throws {
        let recording = Task { try await recorder.start() }
        self.recording = recording
        await attachContextFiles()
        if !isStartCancelled { launchAgent() }
        do {
            try await recording.value
            if isStartCancelled { throw CancellationError() }
        } catch {
            warmUpTask?.cancel()
            await agent?.shutdown()
            agent = nil
            try? environment.store.delete(folder, claudeProjectsDirectory: environment.claudeProjectsDirectory)
            throw error
        }
        hasStarted = true
        if request.answersAutomatically { setAnswersAutomatically(true) }
        Log.meeting.info("meeting session started")
    }

    /// Cancels a meeting that is still getting ready (waiting on a speech model, or on a system
    /// prompt). The sources stop at once, so the microphone is not left open while the model
    /// downloads, and `start()` removes the folder and throws as soon as the recorder lets it go.
    func cancelStart() {
        isStartCancelled = true
        stopAnsweringAutomatically()
        recorder.stopImmediately()
        recording?.cancel()
        warmUpTask?.cancel()
    }

    /// Copies the files the person attached into `context/`, and keeps what could not be copied
    /// for `attachmentNotice`. The copying runs off the main actor: a PDF or a recording of a few
    /// hundred megabytes would freeze the interface for as long as it takes.
    private func attachContextFiles() async {
        if let source = request.continuation {
            let folder = folder
            let carried = await Task.detached(priority: .userInitiated) {
                MeetingFolderWriter.carryOver(from: source.folder, to: folder)
            }.value
            Log.meeting.info("carried \(carried.count, privacy: .public) file(s) over from the meeting this one continues")
        }
        var failed = request.unreadableFiles
        let files = request.files
        if !files.isEmpty {
            let folder = folder
            let outcome = await Task.detached(priority: .userInitiated) { () -> (attached: [MeetingContextFile], failed: [String]) in
                var attached: [MeetingContextFile] = []
                var failed: [String] = []
                for file in files {
                    do {
                        attached.append(try MeetingFolderWriter.attachContextFile(from: file, to: folder))
                    } catch {
                        failed.append(file.lastPathComponent)
                        Log.meeting.error("a context file could not be copied: \(Log.describe(error), privacy: .public)")
                    }
                }
                return (attached, failed)
            }.value
            meeting.contextFiles.append(contentsOf: outcome.attached)
            failed += outcome.failed
            persist()
        }
        attachmentNotice = AttachmentNotice.message(failed: failed)
    }

    /// Starts an agent with the current model over this meeting's session: the first one when the
    /// meeting begins, a replacement when the model is changed. The session is resumed from disk
    /// when it already has a conversation, which the session object works out itself.
    private func launchAgent() {
        guard let executable = environment.claudeExecutable, let sessionID = meeting.agent.sessionID else { return }
        agentGeneration += 1
        let generation = agentGeneration
        let spoken = meeting.spokenLanguage.englishName
        let answer = meeting.answerLanguage.englishName
        let configuration = MeetingAgent.configuration(
            profile: .live,
            executable: executable,
            meetingFolder: folder.url,
            projectsDirectory: environment.claudeProjectsDirectory,
            sessionID: sessionID,
            title: meeting.title,
            model: model,
            allowsWebSearch: request.preset?.allowsWebSearch ?? false,
            spokenLanguage: spoken,
            answerLanguage: answer
        )
        let session = ClaudeStreamSession(configuration: configuration)
        let agent = MeetingAgent(
            runner: session,
            spokenLanguage: spoken,
            answerLanguage: answer,
            terminate: { session.terminateNow() }
        )
        self.agent = agent
        liveSession = session

        // A replacement agent continues a conversation that already holds the context.
        let contextIsInSession = meeting.agent.contextSent
        let context = makeContext()
        warmUpTask = Task { [weak self] in
            do {
                try await session.start()
                if contextIsInSession {
                    await agent.markContextSent()
                } else {
                    try await agent.warmUp(context: context)
                }
                let initialization = await session.lastInitialization
                self?.agentIsWarm(generation: generation, model: initialization?.model, cliVersion: initialization?.cliVersion)
            } catch {
                self?.warmUpFailed(error, generation: generation)
            }
        }
    }

    private func agentIsWarm(generation: Int, model reported: String?, cliVersion: String?) {
        guard generation == agentGeneration else { return }
        agentStatus = .ready
        meeting.applyTurn(reportedModel: reported, cliVersion: cliVersion, contextSent: true)
        persist()
    }

    private func warmUpFailed(_ error: Error, generation: Int) {
        guard generation == agentGeneration else { return }
        // A question that arrives first interrupts the warm-up. That is not a fault: the
        // assistant works, it just does not have the context (the summary adds it if it can).
        if case ClaudeSessionError.interrupted? = error as? ClaudeSessionError {
            agentStatus = .ready
            return
        }
        // The turn ended well but the reply was not READY. The assistant works: after a model that
        // could not answer, the next one answers the question that was left waiting instead.
        if (error as? MeetingAgentError) == .contextNotConfirmed {
            Log.meeting.info("the assistant answered the opening message without confirming it")
            agentStatus = .ready
            return
        }
        let message = Self.message(for: error)
        Log.meeting.error("the assistant could not start: \(Log.describe(error), privacy: .public)")
        agentStatus = .unavailable(message)
    }

    private func makeContext() -> MeetingContext {
        MeetingConversation.context(
            for: meeting,
            folder: folder,
            timeZone: environment.timeZone,
            preset: request.preset,
            extraInstructions: request.extraContext,
            extraAnswerStyle: request.extraAnswerStyle
        )
    }

    // MARK: Asking

    /// Sends a request to the assistant and returns the card its answer streams into. A request
    /// made while another is streaming interrupts it: the earlier card keeps what it had.
    @discardableResult
    func ask(_ action: MeetingAction, screenshot: Data? = nil, automatic: Bool = false) -> UUID {
        // A key pressed twice in a row restarts nothing: the same request is still being answered
        // and nothing new was said since it was sent. A request the assistant makes itself never
        // replaces one that is running, whoever started that.
        if let running = activeAsk,
           automatic || RepeatedRequest.shouldIgnore(
               action, inFlight: running.card.action,
               sentAtRevision: running.revision, currentRevision: recorder.transcriptRevision()
           ) {
            return running.card.id
        }
        interruptCurrentAnswer()
        let card = AnswerCard(action: action, question: Self.question(of: action), askedAt: meetingTime(), isAutomatic: automatic)
        guard agent != nil else {
            var failed = card
            failed.fail(agentStatus.unavailableMessage ?? Self.claudeMissingMessage)
            cards.append(failed)
            return failed.id
        }

        var asked = card
        asked.model = model.storedValue
        cards.append(asked)
        let active = ActiveAsk(card: asked, revision: recorder.transcriptRevision()) { [weak self] value in self?.replace(value) }
        activeAsk = active
        active.task = Task { [weak self] in await self?.run(active, screenshot: screenshot) }
        return card.id
    }

    /// A card that says why a request could not be made at all, such as a screenshot that could not
    /// be taken. It stands where the answer would have.
    @discardableResult
    func addNotice(for action: MeetingAction, message: String) -> UUID {
        interruptCurrentAnswer()
        var card = AnswerCard(action: action, question: Self.question(of: action), askedAt: meetingTime())
        card.fail(message)
        cards.append(card)
        return card.id
    }

    /// Stops the answer being written. Its text so far stays, marked as interrupted.
    func interruptCurrentAnswer() {
        guard let active = activeAsk else { return }
        activeAsk = nil
        active.card.interrupt()
        active.publish(immediately: true)
        // Dropping the stream is what stops the turn: the agent notices the consumer is gone.
        active.task?.cancel()
    }

    var isAnswering: Bool { activeAsk != nil }

    /// Whether there is an assistant at all. Without Claude Code a meeting is transcript-only.
    var hasAssistant: Bool { agent != nil }

    private static func question(of action: MeetingAction) -> String? {
        switch action {
        case .question(let text): text
        case .screenshot(let question): question
        default: nil
        }
    }

    private func run(_ active: ActiveAsk, screenshot: Data?) async {
        // "Answer" answers whatever was said last, and the card quotes it, so the person can see
        // which question it took. It is read now, at the moment of asking, and not after the wait below.
        if active.card.action == .answerLastQuestion { await quoteLastQuestion(in: active) }
        if agentStatus == .starting {
            active.card.activity = Self.gettingReadyActivity
            active.publish(immediately: true)
        }
        await awaitWarmUp()
        guard !Task.isCancelled else { return conclude(active) }
        if active.card.state == .thinking, active.card.activity == Self.gettingReadyActivity {
            active.card.activity = nil
            active.publish(immediately: true)
        }

        let state = await recorder.transcriptState()
        // `now` counts "the last five minutes" from the moment of asking, not from the last line.
        let update = MeetingTranscriptFormatter.update(
            segments: state.filtered, cursor: meeting.agent.cursor, partials: state.partials, names: names, now: meetingTime(),
            tracksRefinement: recorder.refinesSpeech
        )
        let attachment = screenshot.map { save(screenshot: $0, to: active) }
        let languageNote = pendingLanguageNote
        let gaps = pendingGaps
        let message = MeetingAgentRequest(
            action: active.card.action, transcriptUpdate: update.text, screenshot: attachment, languageNote: languageNote,
            gapNote: MeetingPrompt.recordingGapNote(gaps)
        )

        // The agent is read last. Changing the model cancels the request in flight and swaps the
        // agent while the awaits above are suspended, and the one that was retired must not be asked:
        // sending to it would start a second process on the same conversation.
        guard !Task.isCancelled, let agent, let session = liveSession else { return conclude(active) }

        do {
            for try await event in await agent.ask(message) {
                if case .acknowledged = event {
                    acknowledge(update.cursor)
                    if pendingLanguageNote == languageNote { pendingLanguageNote = nil }
                    // Only what this request carried: a gap that came since is for the next one.
                    if pendingGaps.starts(with: gaps) { pendingGaps.removeFirst(gaps.count) }
                }
                active.card.apply(event)
                active.publish(immediately: active.card.isFinished)
            }
        } catch {
            if Task.isCancelled || (error as? ClaudeSessionError) == .interrupted {
                active.card.interrupt()
            } else {
                let message = Self.message(for: error)
                active.card.fail(message)
                if case ClaudeSessionError.notLoggedIn? = error as? ClaudeSessionError {
                    agentStatus = .unavailable(message)
                }
            }
        }
        // What the CLI says it ran is the truth about who answered; the model asked for stands in
        // when it said nothing, as with a request that failed before the process spoke.
        if let reported = await session.lastInitialization?.model {
            active.card.model = reported
            if session === liveSession { meeting.applyTurn(reportedModel: reported) }
        }
        conclude(active)
    }

    static let gettingReadyActivity = "Claude is getting ready…"

    private func quoteLastQuestion(in active: ActiveAsk) async {
        let state = await recorder.transcriptState()
        let turns = TranscriptAssembler.turns(from: state.filtered)
        active.card.question = AskedQuestion.latest(in: turns, partial: state.partials[.them])
        active.publish(immediately: true)
    }

    /// Waits for the opening message to be confirmed, but not for long: a question is more
    /// urgent than the context. Polled, because awaiting the warm-up task itself cannot be cut
    /// short, and a warm-up that hangs would hold the question back for as long as it does.
    private func awaitWarmUp() async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while agentStatus == .starting, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// The text up to `cursor` is now part of the assistant's conversation. It only moves forward:
    /// a late acknowledgement from an interrupted request must not make the next one repeat text.
    private func acknowledge(_ cursor: TranscriptCursor) {
        meeting.applyTurn(cursor: cursor)
        persist()
    }

    /// Ends a request: whatever state the card is in is final, and is written down once.
    private func conclude(_ active: ActiveAsk) {
        guard !active.isConcluded else { return }
        active.isConcluded = true
        if !active.card.isFinished { active.card.interrupt() }
        active.publish(immediately: true)
        if activeAsk === active { activeAsk = nil }
        record(active.card)
        if active.card.isNewsWhenHidden { onAnswerFinished?(active.card) }
    }

    private func replace(_ card: AnswerCard) {
        guard let index = cards.firstIndex(where: { $0.id == card.id }) else { return }
        cards[index] = card
    }

    /// Writes a finished request into the meeting's own records.
    private func record(_ card: AnswerCard) {
        append(MeetingAssistantLog.turnLine(for: card) + "\n", to: folder.turnsFile)
        let hasAnswer = !card.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if card.state == .done || (card.state == .interrupted && hasAnswer) {
            let existing = FileManager.default.fileExists(atPath: folder.assistantFile.path)
            append((existing ? "" : MeetingAssistantLog.fileHeader) + MeetingAssistantLog.entry(for: card), to: folder.assistantFile)
        }
        if let usage = card.usage { meeting.applyTurn(usage: usage) }
        persist()
    }

    /// Saves the JPEG in `screenshots/` and returns what the assistant is told about it.
    private func save(screenshot data: Data, to active: ActiveAsk) -> MeetingAgentRequest.Screenshot {
        let index = meeting.screenshots.count + 1
        let offset = meetingTime()
        let relativePath = "screenshots/" + MeetingAssistantLog.screenshotFileName(index: index, offset: offset)
        do {
            let url = folder.resolve(relativePath: relativePath)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            meeting.screenshots.append(MeetingScreenshot(index: index, file: relativePath, offsetSeconds: offset))
            active.card.screenshotPath = relativePath
            active.publish(immediately: true)
            persist()
        } catch {
            Log.meeting.error("a screenshot could not be saved: \(Log.describe(error), privacy: .public)")
        }
        return MeetingAgentRequest.Screenshot(
            jpegData: data, index: index, relativePath: relativePath, takenAt: TranscriptMarkdown.timecode(offset)
        )
    }

    // MARK: Recording controls

    /// Returns whether the recorder is paused once it has settled, which the view model follows.
    func setPaused(_ paused: Bool) async -> Bool {
        let at = meetingTime()
        let isPaused = await recorder.setPaused(paused)
        if isPaused != gapIsPaused {
            gapIsPaused = isPaused
            pendingGaps.append(isPaused ? .paused(at: at) : .resumed(at: at))
        }
        return isPaused
    }

    func setMicrophoneMuted(_ muted: Bool) async {
        let at = meetingTime()
        await recorder.setMicrophoneMuted(muted)
        if muted != gapMicrophoneIsOff {
            gapMicrophoneIsOff = muted
            pendingGaps.append(muted ? .microphoneStopped(at: at) : .microphoneResumed(at: at))
        }
    }

    /// Starts one side's capture again, from the notice that says it stopped. The meeting goes on.
    func restartSource(_ speaker: MeetingSpeaker) async {
        await recorder.restartSource(speaker)
    }

    /// Starts the assistant's process again, for "Retry" on the notice that it is not signed in or
    /// stopped answering. The conversation resumes from disk, as it does after a change of model.
    func restartAssistant() async {
        guard !hasEnded, environment.claudeExecutable != nil else { return }
        agentStatus = .starting
        agentGeneration += 1
        let generation = agentGeneration
        interruptCurrentAnswer()
        warmUpTask?.cancel()
        await agent?.retire()
        guard generation == agentGeneration, !hasEnded else { return }
        launchAgent()
    }

    /// Switches the language both sources listen for, and returns whether the recorder did. The
    /// assistant's own instructions were fixed when its process started, so the next request it
    /// gets carries a note about the change, which is what makes "Say next" follow it at once.
    func setLanguage(_ language: MeetingLanguage) async -> Bool {
        guard await recorder.setLanguage(language, for: nil) else { return false }
        meeting.spokenLanguage = language
        pendingLanguageNote = MeetingPrompt.languageChangeNote(spoken: language.englishName)
        persist()
        return true
    }

    /// Answers with another model from now on, with the conversation intact.
    ///
    /// A process's model is fixed when it starts, so this retires the live one (an answer being
    /// written is stopped first) and starts another over the same session, which resumes from disk
    /// with the new `--model`. The choice is recorded at once; a request made while the new process
    /// starts waits for it. Nothing here touches the recorder, so a model the CLI rejects can only
    /// fail answers, never the recording.
    func switchModel(to choice: MeetingModelChoice) async {
        guard !hasEnded, let retiring = agent, choice != model else { return }
        model = choice
        meeting.agent.model = choice.storedValue
        persist()

        agentStatus = .starting
        // From here on, nothing the old warm-up says counts.
        agentGeneration += 1
        let generation = agentGeneration
        interruptCurrentAnswer()
        warmUpTask?.cancel()
        await retiring.retire()

        // Another switch, or the end of the meeting, took over while the old process was stopping.
        guard generation == agentGeneration, !hasEnded else { return }
        launchAgent()
    }

    // MARK: Stopping

    /// Stops the recorder, which finalises what is still being recognised and writes the
    /// transcript, and says whether the meeting is worth keeping.
    func endRecording() async -> RecordingEnd {
        isEnding = true
        stopAnsweringAutomatically()
        interruptCurrentAnswer()
        // A screen recording noted just before Stop is in the transcript before it is written.
        for note in pendingNotes { await note.value }
        pendingNotes = []
        await recorder.stop()

        let state = await recorder.transcriptState()
        let visible = state.filtered.filter { !$0.isHidden }
        let duration = max(await recorder.elapsed(), visible.map(\.segment.end).max() ?? 0)

        meeting.endedAt = Date()
        meeting.state = .ended
        meeting.transcript = MeetingTranscriptStats(visibleIn: state.filtered, durationSeconds: duration)
        let words = meeting.transcript.words
        persist()
        hasEnded = true
        addRecordingsThatFinishedWhileSaving()
        let answers = cards.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        return RecordingEnd(
            verdict: .decide(
                duration: duration, wordCount: words, answerCount: answers, screenshotCount: meeting.screenshots.count,
                // Whatever the folder holds, in any state: a recording that is still being finished or
                // was left for the next launch is in the folder before the document knows it.
                screenRecordingCount: MeetingRecordingsHeld.count(of: meeting, in: folder)
            ),
            duration: duration,
            wordCount: words
        )
    }

    /// Records a screen recording made during this meeting in its document. Refused once the meeting
    /// has ended: from then on the summary job owns `meeting.json`, and a write from here would put
    /// this copy over its record. The caller then writes it into the saved meeting
    /// (`MeetingLateRecording`).
    ///
    /// One that arrives while the meeting is being ended is kept until it is saved and then added the
    /// same way: the recorder no longer takes notes by then, so the transcript could not learn of it
    /// from here.
    @discardableResult
    func attach(screenRecording entry: MeetingScreenRecording) -> Bool {
        guard !hasEnded else { return false }
        guard !isEnding else {
            recordingsToAddWhenSaved.append(entry)
            return true
        }
        meeting.screenRecordings.append(entry)
        persist()
        // The transcript shows where the video begins, and where it stops and goes on if it was paused,
        // so whoever reads it finds the recording and knows which stretches it does not hold.
        for marker in entry.transcriptMarkers {
            guard let text = marker.text else { continue }
            let recorder = recorder
            pendingNotes.append(Task { await recorder.addNote(text, at: marker.at) })
        }
        return true
    }

    /// The meeting is saved: what finished while it was being saved goes into it now, before anything
    /// else reads or writes the document.
    private func addRecordingsThatFinishedWhileSaving() {
        let entries = recordingsToAddWhenSaved
        recordingsToAddWhenSaved = []
        for entry in entries {
            do {
                try MeetingLateRecording.add(entry, to: folder, in: environment.store, timeZone: environment.timeZone)
            } catch {
                Log.meeting.error("a screen recording that finished while the meeting was saved could not be added: \(Log.describe(error), privacy: .public)")
            }
        }
        // What the entries added is in the document on disk; the copy in memory is not written again.
        if !entries.isEmpty, let saved = environment.store.load(folder) { meeting = saved }
    }

    /// Removes a meeting that holds nothing worth keeping: its folder and its Claude session. Returns
    /// false, and removes nothing, when the folder holds a screen recording.
    ///
    /// The verdict never discards a meeting that holds one, and this is the last line against deleting
    /// the person's file: a recording that appeared since is theirs, and the meeting stays as it was
    /// saved a moment ago.
    @discardableResult
    func discard() async -> Bool {
        warmUpTask?.cancel()
        await agent?.shutdown()
        agent = nil
        guard MeetingRecordingsHeld.filesCount(in: folder) == 0 else {
            Log.meeting.info("meeting kept: its folder holds a screen recording")
            return false
        }
        try? environment.store.delete(folder, claudeProjectsDirectory: environment.claudeProjectsDirectory)
        Log.meeting.info("meeting discarded")
        return true
    }

    /// Finishes a recorded meeting: the root index, and a copy of the Claude session next to the
    /// meeting so it survives Claude Code cleaning its own folder. The summary is not written here:
    /// it is a job on the saved meeting (`summarize(folder:environment:onText:)`), started once this
    /// returns, so that stopping never holds up the next recording.
    func finish() async {
        // The live process goes first: the summary resumes the same conversation in another one.
        warmUpTask?.cancel()
        await agent?.shutdown()
        agent = nil

        if await !environment.store.refreshIndex() {
            Log.meeting.error("writing the meetings index failed")
        }
        Self.backUpClaudeSession(of: meeting, folder: folder, environment: environment)
    }

    /// Records a finished summary in the meeting's files and document. Shared with the summaries
    /// written later from the history.
    static func apply(
        _ outcome: MeetingConversation.Outcome,
        to meeting: inout Meeting,
        folder: MeetingFolder,
        timeZone: TimeZone
    ) throws -> [MeetingActionItem] {
        let body = outcome.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw ClaudeSessionError.failed("Claude returned an empty summary.") }

        try MeetingFolderWriter.write(
            MeetingSummaryParser.document(title: meeting.displayTitle, startedAt: meeting.startedAt, timeZone: timeZone, body: body),
            to: folder.summaryFile
        )
        let items = MeetingSummaryParser.actionItems(in: body)
        meeting.summary = MeetingSummaryInfo(
            generatedAt: Date(),
            model: outcome.model ?? meeting.agent.reportedModel ?? meeting.agent.model,
            preview: MeetingSummaryParser.preview(of: body),
            actionItemCount: items.count,
            taskID: meeting.summary?.taskID,
            noteID: meeting.summary?.noteID
        )
        meeting.state = .summarized
        meeting.applyTurn(
            usage: outcome.usage, cursor: outcome.cursor, reportedModel: outcome.model, cliVersion: outcome.cliVersion,
            contextSent: true, knowsOtherSideName: outcome.cursor != nil
        )
        return items
    }

    /// Copies the meeting's Claude session into its folder, replacing an older copy. Called when the
    /// meeting is finished and again when its summary has been added to the conversation.
    static func backUpClaudeSession(of meeting: Meeting, folder: MeetingFolder, environment: MeetingSessionEnvironment) {
        guard let sessionID = meeting.agent.sessionID else { return }
        let locator = TranscriptLocator(projectsDirectory: environment.claudeProjectsDirectory)
        guard let source = locator.transcriptURL(sessionID: sessionID, cwd: folder.url.path) else { return }
        let destination = MeetingSessionBackup.backupFile(sessionID: sessionID, in: folder)
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            Log.meeting.error("backing up the Claude session failed: \(Log.describe(error), privacy: .public)")
        }
    }

    /// For when the app quits mid-meeting: everything here is synchronous and best effort. The
    /// journal is closed by the recorder, and the meeting is marked so the history can offer to
    /// summarise it.
    func stopImmediately() {
        stopAnsweringAutomatically()
        recorder.stopImmediately()
        agent?.terminateNow()
        // Still getting ready: nothing was recorded, so there is no meeting to mark as interrupted.
        // Leaving the folder would put an empty one in the history at the next launch.
        if !hasStarted, meeting.state == .recording {
            try? environment.store.delete(folder, claudeProjectsDirectory: environment.claudeProjectsDirectory)
            return
        }
        guard meeting.state == .recording else { return }
        meeting.state = .interrupted
        meeting.endedAt = Date()
        persist()
    }

    // MARK: Files

    /// Does nothing once the meeting has ended: from then on the summary job owns `meeting.json`,
    /// and a late write of this copy (a request that finished during Stop, a language switch that
    /// was waiting on a model) would put the old state over the summary's record. `endRecording`
    /// saves for the last time before it sets the flag.
    private func persist() {
        guard !hasEnded else { return }
        do {
            try environment.store.save(meeting, in: folder)
        } catch {
            Log.meeting.error("saving meeting.json failed: \(Log.describe(error), privacy: .public)")
        }
    }

    private func append(_ text: String, to url: URL) {
        let data = Data(text.utf8)
        do {
            if !FileManager.default.fileExists(atPath: url.path) {
                try MeetingFolderWriter.write("", to: url)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            Log.meeting.error("appending to \(url.lastPathComponent, privacy: .public) failed: \(Log.describe(error), privacy: .public)")
        }
    }

    /// Meeting time (seconds since the recording started) now. Asked of the recorder, because the
    /// transcript's times are on its clock, which stops while the Mac sleeps; a wall-clock
    /// date would run ahead of it after the first sleep of a meeting.
    func meetingTime() -> TimeInterval {
        recorder.elapsedNow()
    }

    // MARK: Errors

    /// What the user reads when a request fails. The CLI's own wording for a signed-out account
    /// is replaced by one that says exactly what to do.
    static func message(for error: Error) -> String {
        switch error as? ClaudeSessionError {
        case .notLoggedIn: notSignedInMessage
        case .processFailed: "Claude stopped responding."
        case .some(let known): known.localizedDescription
        case nil: error.localizedDescription
        }
    }
}

extension MeetingSession.AgentStatus {
    var unavailableMessage: String? {
        if case .unavailable(let message) = self { return message }
        return nil
    }
}

// MARK: - Streaming

/// A request in flight. While it runs, `card` is the truth and the session's `cards` array shows
/// what was last published, so streamed text does not redraw the interface on every token.
@MainActor
private final class ActiveAsk {
    var card: AnswerCard
    var task: Task<Void, Never>?
    var isConcluded = false
    /// What the recorder had transcribed when the request was sent (`MeetingRecording.transcriptRevision()`).
    let revision: Int
    private let publisher: ThrottledPublisher<AnswerCard>

    init(card: AnswerCard, revision: Int, publish: @escaping @MainActor (AnswerCard) -> Void) {
        self.card = card
        self.revision = revision
        publisher = ThrottledPublisher(publish: publish)
    }

    func publish(immediately: Bool) {
        publisher.submit(card)
        if immediately { publisher.flush() }
    }
}
