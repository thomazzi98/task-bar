import Foundation

/// What a running turn reports to its caller.
public enum ClaudeTurnEvent: Sendable, Equatable {
    /// The CLI echoed our message: it is part of the session now.
    case acknowledged
    /// The answer so far: the full accumulated text of the current assistant message, not a delta.
    case text(String)
    /// What the model is doing besides writing: "Searching the files", "Retrying…", "Compacting…".
    case activity(String)
    case rateLimitWarning(resetsAt: Date?)
    /// The turn succeeded.
    case finished(ClaudeTurnResult)
}

public enum ClaudeSessionError: Error, Sendable, Equatable, LocalizedError {
    case notLoggedIn
    case rateLimited(resetsAt: Date?)
    case overloaded
    case interrupted
    case timedOut
    /// The process could not start, died, or did not behave. Carries what it printed on standard error.
    case processFailed(String)
    /// The CLI ran the turn and reported an error.
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notLoggedIn:
            "Claude Code is not signed in. Run `claude` in a terminal and sign in with /login."
        case .rateLimited(let resetsAt):
            if let resetsAt {
                "Claude's usage limit is reached. It resets at \(resetsAt.formatted(date: .omitted, time: .shortened))."
            } else {
                "Claude's usage limit is reached."
            }
        case .overloaded:
            "Claude is overloaded right now. Try again in a moment."
        case .interrupted:
            "The request was interrupted."
        case .timedOut:
            "Claude took too long to answer."
        case .processFailed(let detail):
            "Claude Code stopped unexpectedly: \(detail)"
        case .failed(let detail):
            detail
        }
    }
}

/// A conversation with one long-lived Claude Code process, one turn at a time.
///
/// The actor knows nothing about meetings. It owns the child process, speaks the CLI's `stream-json`
/// protocol with it, and guarantees three things the protocol does not:
///
/// - **Turns never overlap.** Sending while a turn runs interrupts that turn first ("latest wins"),
///   and the next message is only written once the CLI has closed the previous turn with its
///   `result`. Two user lines in front of one result would make the CLI queue the second one, and
///   its answer would then be taken for the answer to a later question.
/// - **A stuck process does not stay stuck.** A process that stays silent, ignores an interrupt or
///   dies is replaced by one that resumes the same conversation, and the message is sent again with
///   the same identifier, which the CLI skips if it has seen it.
/// - **The process stays inside its limits.** Each turn the CLI reports its tools and MCP servers;
///   anything beyond what was asked for ends the process.
///
/// Nothing here logs message text.
public actor ClaudeStreamSession {
    public struct Configuration: Sendable {
        public var executable: URL
        /// The folder the process runs in. It must exist; it is also what the tools can see.
        public var workingDirectory: URL
        /// Claude Code's `projects` folder, used to tell whether the session has been saved yet.
        public var projectsDirectory: URL
        public var sessionID: String
        public var sessionName: String
        /// The model for `--model`, or nil to leave it to the user's Claude Code. Fixed for the life
        /// of the session object: another model means another session object over the same
        /// conversation (see `MeetingAgent.retire()`).
        public var model: String?
        public var systemPrompt: String
        public var tools: [String]
        public var profile: ClaudeSessionArguments.Profile
        /// How long the CLI may stay completely silent after a message is written.
        public var firstEventTimeout: TimeInterval
        /// How long one turn may take before it is interrupted.
        public var turnTimeout: TimeInterval
        /// How long an interrupt may go unanswered before the process is stopped.
        public var interruptGrace: TimeInterval
        /// How long `shutdown()` waits for the process to exit by itself after its input is closed.
        public var shutdownTimeout: TimeInterval
        /// How long a stopped process gets to obey SIGTERM before it is killed.
        public var terminationGrace: TimeInterval

        public init(
            executable: URL,
            workingDirectory: URL,
            projectsDirectory: URL,
            sessionID: String,
            sessionName: String,
            model: String?,
            systemPrompt: String,
            tools: [String],
            profile: ClaudeSessionArguments.Profile,
            firstEventTimeout: TimeInterval = 10,
            turnTimeout: TimeInterval? = nil,
            interruptGrace: TimeInterval = 1.5,
            shutdownTimeout: TimeInterval = 3,
            terminationGrace: TimeInterval = 2
        ) {
            self.executable = executable
            self.workingDirectory = workingDirectory
            self.projectsDirectory = projectsDirectory
            self.sessionID = sessionID
            self.sessionName = sessionName
            self.model = model
            self.systemPrompt = systemPrompt
            self.tools = tools
            self.profile = profile
            self.firstEventTimeout = firstEventTimeout
            self.turnTimeout = turnTimeout ?? (profile == .live ? 60 : 300)
            self.interruptGrace = interruptGrace
            self.shutdownTimeout = shutdownTimeout
            self.terminationGrace = terminationGrace
        }

        /// The shell command that continues this conversation in Claude Code itself.
        public var resumeCommand: String {
            Self.resumeCommand(workingDirectory: workingDirectory, sessionID: sessionID)
        }

        /// The same command for a session that is not running, such as a saved meeting's.
        public static func resumeCommand(workingDirectory: URL, sessionID: String) -> String {
            let folder = "'" + workingDirectory.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            return "cd \(folder) && claude --resume \(sessionID)"
        }

        func arguments(start: ClaudeSessionArguments.Start) -> ClaudeSessionArguments {
            ClaudeSessionArguments(model: model, systemPrompt: systemPrompt, tools: tools, profile: profile, start: start)
        }

        /// The arguments the next spawn would use, given what is on disk right now.
        public func plannedArguments() -> ClaudeSessionArguments {
            arguments(start: ClaudeSessionArguments.startMode(
                sessionID: sessionID,
                name: sessionName,
                cwd: workingDirectory.path,
                projectsDirectory: projectsDirectory
            ))
        }
    }

    /// After this many respawns inside the window, the process is assumed to be broken.
    static let respawnLimit = 3
    static let respawnWindow: TimeInterval = 300

    public nonisolated let sessionID: String
    public nonisolated let configuration: Configuration

    private let processBox = ProcessBox()
    private var process: StreamingProcess?
    /// Bumped whenever the process is replaced or dropped, so late events from a dead process are ignored.
    private var generation = 0
    private var readerTask: Task<Void, Never>?
    private var hasCompletedTurn = false
    private var spawnTimes: [Date] = []
    private var lastFailure = ""
    private var initialization: (model: String?, cliVersion: String?)?
    private var rateLimitRejected = false
    private var rateLimitResetsAt: Date?

    private var currentTurn: Turn?
    private var queuedTurn: Turn?
    private var dispatcher: Task<Void, Never>?
    private var nextTurnID = 0

    public init(configuration: Configuration) {
        self.configuration = configuration
        self.sessionID = configuration.sessionID
    }

    deinit {
        processBox.current()?.terminate(gracePeriod: 1)
    }

    public var isRunning: Bool { process != nil }

    /// The model and CLI version the process last reported.
    public var lastInitialization: (model: String?, cliVersion: String?)? { initialization }

    /// Spawns the process if needed and waits for nothing: the CLI only speaks after the first
    /// message. Calling it also clears the respawn budget, which is how a user retries after the
    /// process has kept exiting.
    public func start() async throws {
        spawnTimes.removeAll()
        lastFailure = ""
        try spawnIfNeeded()
    }

    /// Sends one user message and streams the turn. If a turn is already running it is interrupted
    /// first ("latest wins"); the interrupted stream finishes by throwing `.interrupted`.
    public func send(blocks: [ClaudeTurnInput.Block]) -> AsyncThrowingStream<ClaudeTurnEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<ClaudeTurnEvent, Error>.makeStream()
        let turn = Turn(
            id: nextTurnID,
            uuid: UUID().uuidString.lowercased(),
            blocks: blocks,
            continuation: continuation
        )
        nextTurnID += 1
        let turnID = turn.id
        continuation.onTermination = { [weak self] termination in
            // The consumer stopped listening: nobody wants this answer any more.
            guard case .cancelled = termination else { return }
            Task { await self?.consumerCancelled(turnID: turnID) }
        }

        if let superseded = queuedTurn {
            finishStream(superseded, throwing: ClaudeSessionError.interrupted)
        }
        queuedTurn = turn
        if let running = currentTurn {
            requestInterrupt(running, reason: .interrupted)
        }
        if dispatcher == nil {
            dispatcher = Task { await self.dispatchLoop() }
        }
        return stream
    }

    /// Interrupts the running turn, if any, and returns once the process is ready for the next one.
    public func interrupt() async {
        if let queued = queuedTurn {
            queuedTurn = nil
            finishStream(queued, throwing: ClaudeSessionError.interrupted)
        }
        guard let turn = currentTurn else { return }
        requestInterrupt(turn, reason: .interrupted)
        await waitUntilSettled(turn)
    }

    /// Ends the session's process: closes its input, gives it a few seconds to exit by itself, then
    /// stops it. The conversation stays on disk and the next `send` resumes it.
    public func shutdown() async {
        if let queued = queuedTurn {
            queuedTurn = nil
            finishStream(queued, throwing: ClaudeSessionError.interrupted)
        }
        if let turn = currentTurn, !turn.settled {
            finishStream(turn, throwing: turn.endReason ?? .interrupted)
            settle(turn)
        }
        spawnTimes.removeAll()

        guard let child = process else { return }
        process = nil
        processBox.set(nil)
        generation += 1
        readerTask?.cancel()
        readerTask = nil

        child.closeInput()
        if await child.waitForExit(timeout: configuration.shutdownTimeout) == nil {
            child.terminate(gracePeriod: configuration.terminationGrace)
            _ = await child.waitForExit(timeout: configuration.terminationGrace + 2)
        }
    }

    /// A synchronous, best-effort stop for when the app is quitting. Closing the process's input
    /// also makes it exit by itself, so this is belt and braces.
    public nonisolated func terminateNow() {
        processBox.current()?.terminate(gracePeriod: 1)
    }

    // MARK: Turns

    private func dispatchLoop() async {
        while let turn = queuedTurn {
            queuedTurn = nil
            currentTurn = turn
            beginAttempt(turn)
            await waitUntilSettled(turn)
            currentTurn = nil
        }
        dispatcher = nil
    }

    /// Writes the turn's message to a live process, starting one if needed. Everything between
    /// spawning and arming the watchdogs is synchronous, so no event can slip in half way.
    private func beginAttempt(_ turn: Turn) {
        do {
            try spawnIfNeeded()
        } catch {
            finishStream(turn, throwing: error)
            settle(turn)
            return
        }
        guard let process else { return }

        turn.attempt += 1
        turn.sawEventThisAttempt = false
        turn.text = ""
        turn.sawDeltaInMessage = false
        rateLimitRejected = false
        do {
            try process.write(line: turn.line)
        } catch {
            recover(turn, failure: .processFailed(error.localizedDescription))
            return
        }
        armWatchdogs(turn)
    }

    private func armWatchdogs(_ turn: Turn) {
        let id = turn.id
        let attempt = turn.attempt

        turn.firstEventTimer?.cancel()
        turn.firstEventTimer = Task { [timeout = configuration.firstEventTimeout] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            self.firstEventTimedOut(turnID: id, attempt: attempt)
        }

        turn.turnTimer?.cancel()
        turn.turnTimer = Task { [timeout = configuration.turnTimeout] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            self.turnTimedOut(turnID: id)
        }
    }

    private func firstEventTimedOut(turnID: Int, attempt: Int) {
        guard let turn = currentTurn, turn.id == turnID, turn.attempt == attempt,
              !turn.sawEventThisAttempt, !turn.settled
        else { return }
        recover(turn, failure: .processFailed("Claude Code did not respond."))
    }

    private func turnTimedOut(turnID: Int) {
        guard let turn = currentTurn, turn.id == turnID, !turn.settled else { return }
        requestInterrupt(turn, reason: .timedOut)
    }

    /// The process could not take the turn or went away before acknowledging it. The first time,
    /// start a new one that resumes the conversation and send the same message again; after that,
    /// give up.
    private func recover(_ turn: Turn, failure: ClaudeSessionError) {
        cancelTimers(turn)
        discardProcess()
        if let reason = turn.endReason {
            // The turn was being stopped anyway, so a dead process is just a quick answer.
            finishStream(turn, throwing: reason)
            settle(turn)
            return
        }
        guard !turn.retried, !turn.acknowledged else {
            finishStream(turn, throwing: failure)
            settle(turn)
            return
        }
        turn.retried = true
        beginAttempt(turn)
    }

    private func requestInterrupt(_ turn: Turn, reason: ClaudeSessionError) {
        guard !turn.settled else { return }
        if turn.endReason == nil { turn.endReason = reason }
        guard !turn.interruptSent else { return }
        turn.interruptSent = true

        guard let process else {
            hardStop(turn)
            return
        }
        do {
            try process.write(line: ClaudeTurnInput.interrupt(requestID: "taskbar-interrupt-\(turn.id)"))
        } catch {
            hardStop(turn)
            return
        }
        let id = turn.id
        turn.interruptTimer = Task { [grace = configuration.interruptGrace] in
            try? await Task.sleep(for: .seconds(grace))
            guard !Task.isCancelled else { return }
            self.interruptGraceExpired(turnID: id)
        }
    }

    private func interruptGraceExpired(turnID: Int) {
        guard let turn = currentTurn, turn.id == turnID, !turn.settled else { return }
        hardStop(turn)
    }

    /// An interrupt that the CLI ignored: stop the process. The next message starts a fresh one.
    private func hardStop(_ turn: Turn) {
        discardProcess()
        finishStream(turn, throwing: turn.endReason ?? .interrupted)
        settle(turn)
    }

    private func consumerCancelled(turnID: Int) {
        if let queued = queuedTurn, queued.id == turnID {
            queuedTurn = nil
            finishStream(queued, throwing: ClaudeSessionError.interrupted)
        } else if let turn = currentTurn, turn.id == turnID, !turn.streamClosed {
            requestInterrupt(turn, reason: .interrupted)
        }
    }

    // MARK: Events

    private func receive(_ event: ClaudeStreamEvent, generation: Int) {
        guard generation == self.generation else { return }

        if let turn = currentTurn, !turn.settled {
            turn.sawEventThisAttempt = true
            turn.firstEventTimer?.cancel()
        }

        switch event {
        case .controlRequest(let requestID):
            // Nothing here handles the CLI's requests. Refusing quickly keeps it from waiting.
            try? process?.write(line: ClaudeTurnInput.denial(requestID: requestID))
            return
        case .initialized(_, let model, let tools, let servers, let version):
            initialization = (model, version)
            if let problem = initializationProblem(tools: tools, servers: servers) {
                discardProcess()
                if let turn = currentTurn, !turn.settled {
                    finishStream(turn, throwing: ClaudeSessionError.processFailed(problem))
                    settle(turn)
                }
            }
            return
        default:
            break
        }

        guard let turn = currentTurn, !turn.settled else { return }
        switch event {
        case .userEcho(let uuid):
            if uuid == turn.uuid { acknowledge(turn) }
        case .messageStarted:
            // One request can span several assistant messages when tools are used. The answer is
            // the last one, so each message starts the visible text over.
            turn.text = ""
            turn.sawDeltaInMessage = false
        case .textDelta(let delta):
            turn.text += delta
            turn.sawDeltaInMessage = true
            emit(turn, .text(turn.text))
        case .toolUseStarted(let name):
            emit(turn, .activity(Self.activity(forTool: name)))
        case .assistantMessage(let text, let error):
            if let error { turn.assistantError = error }
            // Without streamed deltas (partial messages not honoured), the finished message is the text.
            if !turn.sawDeltaInMessage, !text.isEmpty {
                turn.text = text
                emit(turn, .text(text))
            }
        case .rateLimit(let status, let resetsAt):
            switch status {
            case "rejected":
                rateLimitRejected = true
                rateLimitResetsAt = resetsAt
            case "allowed_warning":
                emit(turn, .rateLimitWarning(resetsAt: resetsAt))
            default:
                break
            }
        case .apiRetry:
            emit(turn, .activity("Retrying…"))
        case .compacting:
            emit(turn, .activity("Compacting…"))
        case .result(let result):
            complete(turn, with: result)
        case .status, .controlResponse, .controlRequest, .initialized, .ignored:
            break
        }
    }

    private func acknowledge(_ turn: Turn) {
        guard !turn.acknowledged else { return }
        turn.acknowledged = true
        emit(turn, .acknowledged)
    }

    private func complete(_ turn: Turn, with result: ClaudeTurnResult) {
        if let error = failure(for: result, in: turn) {
            finishStream(turn, throwing: error)
        } else {
            hasCompletedTurn = true
            // A successful turn without an echo (the CLI skipped a message it had already seen)
            // still means the message is in the session.
            acknowledge(turn)
            emit(turn, .finished(result))
            finishStream(turn)
        }
        settle(turn)
    }

    /// Maps an error `result` to the failure the caller should see, or `nil` for success.
    private func failure(for result: ClaudeTurnResult, in turn: Turn) -> ClaudeSessionError? {
        guard result.isError else { return nil }
        let text = result.text ?? ""

        if turn.assistantError == "authentication_failed"
            || text.contains("Not logged in") || text.contains("/login")
            || result.apiErrorStatus == 401 || result.apiErrorStatus == 403 {
            return .notLoggedIn
        }
        if result.apiErrorStatus == 429 || rateLimitRejected {
            return .rateLimited(resetsAt: rateLimitResetsAt)
        }
        if let status = result.apiErrorStatus, status >= 500 {
            return .overloaded
        }
        if let reason = turn.endReason {
            return reason
        }
        if result.terminalReason == "aborted_streaming" {
            return .interrupted
        }
        return .failed(text.isEmpty ? result.subtype : text)
    }

    private func emit(_ turn: Turn, _ event: ClaudeTurnEvent) {
        guard !turn.streamClosed else { return }
        turn.continuation.yield(event)
    }

    private func finishStream(_ turn: Turn, throwing error: Error? = nil) {
        guard !turn.streamClosed else { return }
        turn.streamClosed = true
        if let error {
            turn.continuation.finish(throwing: error)
        } else {
            turn.continuation.finish()
        }
    }

    /// Releases whoever waits for the turn to be over. Only a turn that has settled lets the next
    /// message be written.
    private func settle(_ turn: Turn) {
        guard !turn.settled else { return }
        turn.settled = true
        cancelTimers(turn)
        let waiters = turn.settleWaiters
        turn.settleWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    private func waitUntilSettled(_ turn: Turn) async {
        guard !turn.settled else { return }
        await withCheckedContinuation { turn.settleWaiters.append($0) }
    }

    private func cancelTimers(_ turn: Turn) {
        turn.firstEventTimer?.cancel()
        turn.turnTimer?.cancel()
        turn.interruptTimer?.cancel()
    }

    private static func activity(forTool name: String) -> String {
        switch name {
        case "Read": "Reading a file"
        case "Grep": "Searching the files"
        case "Glob": "Looking for files"
        case "WebSearch": "Searching the web"
        default: "Using \(name)"
        }
    }

    // MARK: Process

    /// The CLI reports its tools and MCP servers at the start of every turn. A process that shows
    /// more than was asked for ignored our flags and must not be talked to.
    private func initializationProblem(tools: [String], servers: [String]) -> String? {
        let allowed = Set(ClaudeSessionArguments.sanitizedTools(configuration.tools))
        let unexpected = tools.filter { !allowed.contains($0) }
        if !unexpected.isEmpty {
            return "Claude Code started with tools this app does not allow: \(unexpected.joined(separator: ", "))."
        }
        if !servers.isEmpty {
            return "Claude Code started with MCP servers this app does not allow."
        }
        return nil
    }

    private func spawnIfNeeded() throws {
        guard process == nil else { return }

        let now = Date()
        spawnTimes.removeAll { now.timeIntervalSince($0) > Self.respawnWindow }
        guard spawnTimes.count <= Self.respawnLimit else {
            throw ClaudeSessionError.processFailed(
                "Claude Code keeps exiting: \(lastFailure.isEmpty ? "no details" : lastFailure)"
            )
        }

        // After a turn has succeeded the session is certainly saved. Before that, the file on
        // disk tells whether an earlier, interrupted spawn got as far as saving anything.
        let start: ClaudeSessionArguments.Start = hasCompletedTurn
            ? .resume(sessionID: configuration.sessionID)
            : ClaudeSessionArguments.startMode(
                sessionID: configuration.sessionID,
                name: configuration.sessionName,
                cwd: configuration.workingDirectory.path,
                projectsDirectory: configuration.projectsDirectory
            )
        let launch = configuration.arguments(start: start)
        let child = StreamingProcess(
            executable: configuration.executable,
            arguments: launch.arguments,
            workingDirectory: configuration.workingDirectory,
            environment: launch.environment
        )
        do {
            try child.start()
        } catch {
            lastFailure = error.localizedDescription
            throw ClaudeSessionError.processFailed(error.localizedDescription)
        }
        spawnTimes.append(now)

        generation += 1
        let currentGeneration = generation
        process = child
        processBox.set(child)

        // While the process lives, the Agents tab must not list it as a session the user is driving.
        if let pid = child.processIdentifier {
            OwnedProcesses.insert(pid)
            Task.detached {
                _ = await child.waitForExit()
                OwnedProcesses.remove(pid)
            }
        }

        let lines = child.lines
        readerTask = Task.detached { [weak self] in
            for await line in lines {
                await self?.receive(ClaudeStreamParser.parse(line), generation: currentGeneration)
            }
            await self?.streamEnded(generation: currentGeneration)
        }
    }

    /// The process's output ended: it exited, or was stopped.
    private func streamEnded(generation: Int) async {
        guard generation == self.generation, let child = process else { return }
        let exit = await child.waitForExit()
        // The await let other work run; a replacement may have taken over meanwhile.
        guard generation == self.generation, process === child else { return }

        process = nil
        processBox.set(nil)
        self.generation += 1
        readerTask = nil
        lastFailure = exit.standardErrorTail.isEmpty
            ? "Claude Code exited with status \(exit.status)."
            : exit.standardErrorTail

        guard let turn = currentTurn, !turn.settled else { return }
        recover(turn, failure: .processFailed(lastFailure))
    }

    /// Stops the current process and makes sure nothing it still says is heard.
    private func discardProcess() {
        guard let child = process else { return }
        process = nil
        processBox.set(nil)
        generation += 1
        readerTask?.cancel()
        readerTask = nil
        child.terminate(gracePeriod: configuration.terminationGrace)
    }
}

// MARK: Support types

extension ClaudeStreamSession {
    /// A message and the state of its turn. Only the session touches it, always on the actor.
    private final class Turn {
        let id: Int
        let uuid: String
        let line: Data
        let continuation: AsyncThrowingStream<ClaudeTurnEvent, Error>.Continuation

        /// The accumulated text of the assistant message being streamed.
        var text = ""
        var sawDeltaInMessage = false
        var assistantError: String?

        /// How many times the message was written. The first event watchdog belongs to one attempt.
        var attempt = 0
        var sawEventThisAttempt = false
        var retried = false
        var acknowledged = false

        /// Why the turn is being stopped, when we are the ones stopping it.
        var endReason: ClaudeSessionError?
        var interruptSent = false
        /// The caller's stream has been finished.
        var streamClosed = false
        /// The CLI has closed the turn (or the process is gone), so the next message may be written.
        var settled = false
        var settleWaiters: [CheckedContinuation<Void, Never>] = []

        var firstEventTimer: Task<Void, Never>?
        var turnTimer: Task<Void, Never>?
        var interruptTimer: Task<Void, Never>?

        init(
            id: Int,
            uuid: String,
            blocks: [ClaudeTurnInput.Block],
            continuation: AsyncThrowingStream<ClaudeTurnEvent, Error>.Continuation
        ) {
            self.id = id
            self.uuid = uuid
            self.line = ClaudeTurnInput.userMessage(uuid: uuid, blocks: blocks)
            self.continuation = continuation
        }
    }

    /// Lets `terminateNow()` reach the current process without entering the actor.
    private final class ProcessBox: @unchecked Sendable {
        private let lock = NSLock()
        private var process: StreamingProcess?

        func set(_ process: StreamingProcess?) { lock.withLock { self.process = process } }
        func current() -> StreamingProcess? { lock.withLock { process } }
    }
}
