import Foundation
import TaskBarCore

/// Where Whisper runs, and when: the one `WhisperServer` of the app, the line of requests waiting for
/// it, and the rules for how long it lives.
///
/// Nothing runs while the app is idle. The server starts when a meeting that has the setting on
/// begins, or when a dictation starts, and ends when the meeting ends or a minute after the last
/// dictation. It is asked one thing at a time, in the order of `RefinementQueue`: dictation first, a
/// meeting's segments oldest first, and a segment that has waited ten seconds is given up, because
/// its text would arrive after the person has moved on and Apple's text is there already.
actor WhisperService {
    enum Failure: Error, Equatable {
        case dropped
        case cancelled
        case unavailable
        case failed(String)
    }

    private struct Work: Sendable {
        var pieces: [[Int16]]
        var language: String
        var prompt: String?
        /// What the live recogniser wrote, for the guard on each piece. Empty for a dictation, which
        /// judges the joined text against its own after the answer.
        var live: String
        /// A meeting's segment, which is refused once the meeting has been given up on, as opposed
        /// to a dictation, which never is.
        var isForMeeting: Bool
    }

    private struct Pending: Sendable {
        var work: Work
        var continuation: CheckedContinuation<Result<String, Failure>, Never>
    }

    private var server: WhisperServer?
    private var configuration: (server: URL, model: URL)?
    private let box = ServerBox()

    private var queue = RefinementQueue<Pending>()
    private var isDraining = false
    /// When the server is needed and when it may stop: the rule is `WhisperServerLifetime`'s.
    private var lifetime: WhisperServerLifetime
    private var idleTask: Task<Void, Never>?
    private var warmUp: Task<Void, Never>?

    private var counts = RefinementStatistics()
    private var failures = WhisperFailurePolicy()

    /// The delays are what a check shortens, so that it need not wait minutes to see the server stop.
    /// - Parameters:
    ///   - dictationLinger: how long the server stays up after a dictation.
    ///   - pauseLinger: how long it stays up while a meeting is paused.
    init(
        dictationLinger: TimeInterval = WhisperServerLifetime.defaultDictationLinger,
        pauseLinger: TimeInterval = WhisperServerLifetime.defaultPauseLinger
    ) {
        lifetime = WhisperServerLifetime(dictationLinger: dictationLinger, pauseLinger: pauseLinger)
    }

    // MARK: Meeting

    /// A meeting begins with the second pass on. The server starts at once and in the background:
    /// the first segment is seconds away, and a request that comes before it is ready waits for it.
    func beginMeeting(server: URL, model: URL) -> Bool {
        configure(server: server, model: model)
        lifetime.beginMeeting()
        failures.resetForMeeting()
        counts = RefinementStatistics()
        idleTask?.cancel()
        startInBackground()
        return true
    }

    func endMeeting() async {
        lifetime.endMeeting()
        // Giving up was for this meeting: what the next dictation or meeting does starts afresh.
        failures.resetForMeeting()
        for pending in queue.removeAll() { pending.continuation.resume(returning: .failure(.cancelled)) }
        // A request on its way finishes, and `drain` stops the server when it is idle; with none on
        // its way, it stops here.
        if !isDraining { await stopIfIdle() }
    }

    /// The meeting is paused: nothing is said, so nothing more will be sent. The server stays up for
    /// the pause linger, in case it is short, and stops if the pause goes on.
    func pauseMeeting() async {
        lifetime.pauseMeeting(at: now())
        await stopIfIdle()
    }

    /// The meeting records again. The server is started if the pause outlasted the linger and it was
    /// stopped; a segment finished before it is up waits for it, and is given up after ten seconds
    /// like any other, which leaves Apple's text.
    func resumeMeeting() {
        lifetime.resumeMeeting()
        idleTask?.cancel()
        idleTask = nil
        startInBackground()
    }

    func refine(_ job: RefinementJob) async -> RefinementOutcome {
        guard lifetime.isMeetingActive, failures.allows(forMeeting: true) else { return .failed("unavailable") }
        let result = await submit(
            Work(
                pieces: job.pieces, language: WhisperServerProtocol.languageCode(for: job.language),
                prompt: job.prompt, live: job.live, isForMeeting: true
            ),
            priority: .meeting
        )
        switch result {
        case .success(let text): return .text(text)
        case .failure(.dropped): return .dropped
        case .failure(.cancelled): return .cancelled
        case .failure(.unavailable): return .failed("unavailable")
        case .failure(.failed(let reason)): return .failed(reason)
        }
    }

    func statistics() -> RefinementStatistics {
        var snapshot = counts
        snapshot.serverProcessIdentifier = box.server?.processIdentifier
        return snapshot
    }

    // MARK: Dictation

    /// A dictation begins: gets the server ready while the person speaks, so that what they dictated
    /// is rewritten as soon as they stop.
    func warmForDictation(server: URL, model: URL) {
        configure(server: server, model: model)
        lifetime.dictationWarmed(at: now())
        idleTask?.cancel()
        startInBackground()
    }

    /// A dictation that warmed the server is over, whether or not it sent anything: nothing more is
    /// coming for it, so the server may stop after its linger. Safe to call for a dictation that never
    /// warmed it, and more than once.
    func dictationEnded() async {
        guard lifetime.dictationEnded(at: now()) else { return }
        await stopIfIdle()
    }

    /// The text of what was dictated, ahead of anything a meeting is waiting for. Pieces are sent
    /// in order and their texts joined.
    func transcribeDictation(
        pieces: [[Int16]],
        language: String,
        prompt: String?,
        server: URL,
        model: URL
    ) async throws -> String {
        configure(server: server, model: model)
        lifetime.dictationUsed(at: now())
        idleTask?.cancel()
        let result = await submit(
            Work(pieces: pieces, language: language, prompt: prompt, live: "", isForMeeting: false), priority: .dictation
        )
        lifetime.dictationUsed(at: now())
        await stopIfIdle()
        return try result.get()
    }

    // MARK: Ending

    /// For the app quitting: the server and its supervisor are ended without waiting.
    nonisolated func terminateNow() {
        box.server?.terminateNow()
    }

    // MARK: Private

    private func configure(server newServer: URL, model newModel: URL) {
        if let configuration, configuration.server == newServer, configuration.model == newModel, server != nil { return }
        let old = server
        configuration = (newServer, newModel)
        let fresh = WhisperServer(server: newServer, model: newModel)
        server = fresh
        box.server = fresh
        if let old { Task { await old.stop() } }
    }

    private func startInBackground() {
        guard let server else { return }
        warmUp?.cancel()
        warmUp = Task {
            do {
                try await server.start()
            } catch is CancellationError {
                // Stopped before it was ready.
            } catch {
                Log.voice.error("whisper-server did not start: \(Log.describe(error), privacy: .public)")
            }
        }
    }

    private func submit(_ work: Work, priority: RefinementQueue<Pending>.Priority) async -> Result<String, Failure> {
        await withCheckedContinuation { continuation in
            let dropped = queue.push(Pending(work: work, continuation: continuation), priority: priority, at: now())
            for pending in dropped {
                counts.dropped += 1
                pending.continuation.resume(returning: .failure(.dropped))
            }
            if !isDraining {
                isDraining = true
                Task { await self.drain() }
            }
        }
    }

    private func drain() async {
        while true {
            let (next, dropped) = queue.pop(at: now())
            for pending in dropped {
                counts.dropped += 1
                pending.continuation.resume(returning: .failure(.dropped))
            }
            guard let next else { break }
            next.continuation.resume(returning: await run(next.work))
        }
        // Nothing suspends between the empty queue above and this, so no request slips in between.
        isDraining = false
        await stopIfIdle()
    }

    private func run(_ work: Work) async -> Result<String, Failure> {
        guard failures.allows(forMeeting: work.isForMeeting), let server else { return .failure(.unavailable) }
        let started = ProcessInfo.processInfo.systemUptime
        do {
            try await server.start()
            var texts: [String] = []
            for piece in work.pieces {
                let request = WhisperServerProtocol.Request(
                    wav: WAVEncoder.encode(piece), language: work.language, prompt: work.prompt
                )
                counts.requests += 1
                let requestStarted = ProcessInfo.processInfo.systemUptime
                let text = try await server.transcribe(request)
                counts.serverSeconds += ProcessInfo.processInfo.systemUptime - requestStarted
                // An answer in several pieces is joined, and a stock phrase at the end of real text would
                // pass as part of it: each piece is looked at on its own.
                if work.pieces.count > 1, RefinementGuard.isStockPhraseAlone(text, live: work.live) {
                    counts.silentPiecesLeftOut += 1
                    continue
                }
                if !text.isEmpty { texts.append(text) }
            }
            failures.succeeded()
            return .success(texts.joined(separator: " "))
        } catch {
            counts.failed += 1
            counts.serverSeconds += ProcessInfo.processInfo.systemUptime - started
            Log.voice.error("a Whisper request failed: \(Log.describe(error), privacy: .public)")
            await noteFailure(of: server, duringMeeting: work.isForMeeting)
            return .failure(.failed(error.localizedDescription))
        }
    }

    /// A server that keeps failing is started again, and a meeting in which that does not help goes
    /// on without Whisper: a second pass that does not work must not cost the meeting anything.
    private func noteFailure(of failed: WhisperServer, duringMeeting: Bool) async {
        switch failures.failed(duringMeeting: duringMeeting) {
        case .none:
            return
        case .restartServer:
            await failed.stop()
        case .giveUpOnMeeting:
            Log.voice.error("Whisper is given up for this meeting")
            // The meeting asks for nothing more, so it no longer keeps the server up: a dictation may
            // still start it.
            lifetime.endMeeting()
            await failed.stop()
        }
    }

    private func scheduleIdleStop(at deadline: TimeInterval) {
        idleTask?.cancel()
        // A little past the deadline, so that waking up never finds it a moment away.
        let wait = max(deadline - now(), 0) + 0.05
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.stopIfIdle()
        }
    }

    /// Requests waiting, and the one being answered.
    private var pendingRequests: Int { queue.count + (isDraining ? 1 : 0) }

    /// Stops the server if nothing needs it, or arranges to when the linger is over.
    private func stopIfIdle() async {
        switch lifetime.verdict(at: now(), pendingRequests: pendingRequests) {
        case .needed:
            return
        case .lingering(let deadline):
            scheduleIdleStop(at: deadline)
        case .unneeded:
            idleTask?.cancel()
            idleTask = nil
            warmUp?.cancel()
            guard let server else { return }
            await server.stop()
            Log.voice.info("whisper-server stopped, nothing is using it")
        }
    }

    private func now() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }
}

/// The server, behind a lock, for `terminateNow`, which cannot wait for the actor.
private final class ServerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var current: WhisperServer?

    var server: WhisperServer? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }
}

/// A `SpeechRefining` for one meeting: the service, and the files it was set up with when the
/// meeting began.
struct WhisperRefiner: SpeechRefining {
    let service: WhisperService
    let server: URL
    let model: URL

    func begin() async -> Bool { await service.beginMeeting(server: server, model: model) }
    func refine(_ job: RefinementJob) async -> RefinementOutcome { await service.refine(job) }
    func pause() async { await service.pauseMeeting() }
    func resume() async { await service.resumeMeeting() }
    func end() async { await service.endMeeting() }
    func statistics() async -> RefinementStatistics { await service.statistics() }
}
