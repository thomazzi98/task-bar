import Foundation

/// What the meeting agent needs from a Claude process: send a message, stop the current turn, shut
/// down. `ClaudeStreamSession` is the real one; tests use an in-memory stand-in.
public protocol ClaudeTurnRunning: Sendable {
    func send(blocks: [ClaudeTurnInput.Block]) async -> AsyncThrowingStream<ClaudeTurnEvent, Error>
    func interrupt() async
    func shutdown() async
}

extension ClaudeStreamSession: ClaudeTurnRunning {}

/// The meeting assistant: one long-lived conversation that knows the meeting's context, is told
/// what was said as the meeting goes on and answers what the user asks.
///
/// The agent does not own the transcript. The caller decides what text goes with each request and
/// moves its own cursor forward when it sees `.acknowledged`, which is the moment the text is
/// really part of the session. A request that fails before that has not consumed anything, so the
/// next one can carry the same text again.
public actor MeetingAgent {
    private let runner: any ClaudeTurnRunning
    private let terminateProcess: (@Sendable () -> Void)?
    public nonisolated let spokenLanguage: String
    public nonisolated let answerLanguage: String

    /// Whether the session already holds the meeting context, so it is not sent twice.
    public private(set) var isContextSent = false
    private var warmUpTask: Task<Void, Error>?

    /// - Parameters:
    ///   - spokenLanguage: What the meeting is spoken in, for text the user will say aloud.
    ///   - answerLanguage: What everything else is written in.
    ///   - terminate: A synchronous stop for when the app quits. `live` and `summary` set it.
    public init(
        runner: any ClaudeTurnRunning,
        spokenLanguage: String,
        answerLanguage: String,
        terminate: (@Sendable () -> Void)? = nil
    ) {
        self.runner = runner
        self.spokenLanguage = spokenLanguage
        self.answerLanguage = answerLanguage
        self.terminateProcess = terminate
    }

    /// Sends the meeting context and waits for the assistant to confirm it with READY. Does nothing
    /// when the context was already sent. If asking starts first, the context is simply not there:
    /// requests do not depend on it.
    public func warmUp(context: MeetingContext) async throws {
        if isContextSent { return }
        if let running = warmUpTask {
            try await running.value
            return
        }
        let task = Task { try await self.confirmContext(context) }
        warmUpTask = task
        defer { warmUpTask = nil }
        try await task.value
    }

    /// For a resumed meeting whose context is already in the session.
    public func markContextSent() {
        isContextSent = true
    }

    /// Asks for something. The stream ends when the answer is complete, or throws.
    public func ask(_ request: MeetingAgentRequest) -> AsyncThrowingStream<MeetingAgentEvent, Error> {
        stream(blocks: MeetingPrompt.blocks(for: request, spokenLanguage: spokenLanguage, answerLanguage: answerLanguage))
    }

    /// Asks for the summary after the meeting. `headings` are the six section titles in order.
    /// `renameNote` tells a resumed conversation the other side has a new name, which the summary
    /// must use although the transcript it holds says the old one.
    public func summarize(
        transcriptUpdate: String?,
        headings: [String],
        renameNote: String? = nil
    ) -> AsyncThrowingStream<MeetingAgentEvent, Error> {
        var blocks: [ClaudeTurnInput.Block] = []
        if let note = renameNote, !note.isEmpty {
            blocks.append(.text(note))
        }
        if let update = transcriptUpdate, !update.isEmpty {
            blocks.append(.text(update))
        }
        blocks.append(.text(MeetingPrompt.summaryRequest(answerLanguage: answerLanguage, headings: headings)))
        return stream(blocks: blocks)
    }

    /// Stops the answer being written, if there is one.
    public func cancel() async {
        await runner.interrupt()
    }

    public func shutdown() async {
        await runner.shutdown()
    }

    /// Ends this agent so another can take over the same conversation, which is how the model is
    /// changed: the process's `--model` is fixed when it starts. An answer being written is
    /// interrupted first, so the conversation records it as stopped and not as cut off, and only
    /// then is the process shut down. Nothing is lost; the next process resumes from disk.
    public func retire() async {
        await runner.interrupt()
        await runner.shutdown()
    }

    /// A synchronous, best-effort stop of the process, for when the app quits.
    public nonisolated func terminateNow() {
        terminateProcess?()
    }

    // MARK: Private

    private func confirmContext(_ context: MeetingContext) async throws {
        let events = await runner.send(blocks: [.text(MeetingPrompt.contextMessage(context))])
        var reply = ""
        var finished = false
        for try await event in events {
            switch event {
            case .text(let text):
                reply = text
            case .finished(let result):
                finished = true
                if let text = result.text, !text.isEmpty { reply = text }
            case .acknowledged, .activity, .rateLimitWarning:
                break
            }
        }
        guard finished, reply.uppercased().contains("READY") else { throw MeetingAgentError.contextNotConfirmed }
        isContextSent = true
    }

    private func stream(blocks: [ClaudeTurnInput.Block]) -> AsyncThrowingStream<MeetingAgentEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<MeetingAgentEvent, Error>.makeStream()
        let runner = self.runner
        let pump = Task { await Self.pump(runner: runner, blocks: blocks, into: continuation) }
        // Dropping the stream cancels the pump, which in turn stops the turn.
        continuation.onTermination = { _ in pump.cancel() }
        return stream
    }

    /// Forwards one turn's events, timing the first token and the whole turn. It runs off the
    /// actor, so a slow consumer cannot hold up the agent's other work.
    private static func pump(
        runner: any ClaudeTurnRunning,
        blocks: [ClaudeTurnInput.Block],
        into continuation: AsyncThrowingStream<MeetingAgentEvent, Error>.Continuation
    ) async {
        let clock = ContinuousClock()
        let started = clock.now
        var firstToken: TimeInterval?
        var latestText = ""
        do {
            for try await event in await runner.send(blocks: blocks) {
                switch event {
                case .acknowledged:
                    continuation.yield(.acknowledged)
                case .text(let text):
                    if firstToken == nil, !text.isEmpty { firstToken = seconds(clock.now - started) }
                    latestText = text
                    continuation.yield(.answer(text))
                case .activity(let description):
                    continuation.yield(.activity(description))
                case .rateLimitWarning(let resetsAt):
                    continuation.yield(.rateLimitWarning(resetsAt: resetsAt))
                case .finished(let result):
                    // The result carries the final message's text; what was streamed is the fallback.
                    let reported = result.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    continuation.yield(.finished(
                        text: reported.isEmpty ? latestText.trimmingCharacters(in: .whitespacesAndNewlines) : reported,
                        usage: result.usage,
                        firstTokenLatency: firstToken,
                        duration: seconds(clock.now - started)
                    ))
                }
            }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}

// MARK: Factories

extension MeetingAgent {
    /// How a meeting's process is started: the folder it works in, how it is named in Claude Code's
    /// own session list, its instructions and which tools it may use.
    public static func configuration(
        profile: ClaudeSessionArguments.Profile,
        executable: URL,
        meetingFolder: URL,
        projectsDirectory: URL,
        sessionID: String,
        title: String,
        model: MeetingModelChoice,
        allowsWebSearch: Bool,
        spokenLanguage: String,
        answerLanguage: String
    ) -> ClaudeStreamSession.Configuration {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return ClaudeStreamSession.Configuration(
            executable: executable,
            workingDirectory: meetingFolder,
            projectsDirectory: projectsDirectory,
            sessionID: sessionID,
            sessionName: trimmedTitle.isEmpty ? "TaskBar meeting" : "TaskBar meeting: \(trimmedTitle)",
            model: model.modelArgument,
            systemPrompt: MeetingPrompt.systemPrompt(spokenLanguage: spokenLanguage, answerLanguage: answerLanguage),
            tools: ["Read", "Grep", "Glob"] + (allowsWebSearch ? ["WebSearch"] : []),
            profile: profile
        )
    }

    /// The agent for answers during a meeting: low effort, so a warm process answers within seconds.
    public static func live(
        executable: URL,
        meetingFolder: URL,
        projectsDirectory: URL,
        sessionID: String,
        title: String,
        model: MeetingModelChoice,
        allowsWebSearch: Bool,
        spokenLanguage: String,
        answerLanguage: String
    ) -> MeetingAgent {
        make(
            profile: .live, executable: executable, meetingFolder: meetingFolder, projectsDirectory: projectsDirectory,
            sessionID: sessionID, title: title, model: model, allowsWebSearch: allowsWebSearch,
            spokenLanguage: spokenLanguage, answerLanguage: answerLanguage
        )
    }

    /// The agent for the summary after the meeting: the same session, at medium effort (see
    /// `ClaudeSessionArguments.Profile.summaryEffort`), with five minutes for the turn.
    public static func summary(
        executable: URL,
        meetingFolder: URL,
        projectsDirectory: URL,
        sessionID: String,
        title: String,
        model: MeetingModelChoice,
        allowsWebSearch: Bool,
        spokenLanguage: String,
        answerLanguage: String
    ) -> MeetingAgent {
        make(
            profile: .summary, executable: executable, meetingFolder: meetingFolder, projectsDirectory: projectsDirectory,
            sessionID: sessionID, title: title, model: model, allowsWebSearch: allowsWebSearch,
            spokenLanguage: spokenLanguage, answerLanguage: answerLanguage
        )
    }

    private static func make(
        profile: ClaudeSessionArguments.Profile,
        executable: URL,
        meetingFolder: URL,
        projectsDirectory: URL,
        sessionID: String,
        title: String,
        model: MeetingModelChoice,
        allowsWebSearch: Bool,
        spokenLanguage: String,
        answerLanguage: String
    ) -> MeetingAgent {
        let session = ClaudeStreamSession(configuration: configuration(
            profile: profile, executable: executable, meetingFolder: meetingFolder,
            projectsDirectory: projectsDirectory, sessionID: sessionID, title: title, model: model,
            allowsWebSearch: allowsWebSearch, spokenLanguage: spokenLanguage, answerLanguage: answerLanguage
        ))
        return MeetingAgent(
            runner: session,
            spokenLanguage: spokenLanguage,
            answerLanguage: answerLanguage,
            terminate: { session.terminateNow() }
        )
    }
}
