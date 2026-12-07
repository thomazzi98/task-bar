import Foundation
import Testing
@testable import TaskBarCore

/// A stand-in for the `claude` CLI: a shell script that records how it was started and what it was
/// sent, and answers with canned lines from the real captures. Each test supplies a `handle`
/// function that decides what to print for every line the session writes.
///
/// Logs, all under `root/log`: `spawns` (one tab-separated argv per start), `pids`, `stdin`
/// (every line received), `order` (USER / CONTROL / RESULT, in the order they happened),
/// `cwd` and `env`.
final class FakeClaude: @unchecked Sendable {
    let root: TemporaryDirectory
    let meeting: URL
    let projects: URL
    let executable: URL
    let sessionID = UUID().uuidString.lowercased()

    private static let fixtures: [String: String] = [
        "init": StreamFixture.initialized,
        "init_bash": StreamFixture.initializedWithBash,
        "init_mcp": StreamFixture.initializedWithMCP,
        "init_web": StreamFixture.initializedWithWebSearch,
        "status": StreamFixture.status,
        "message_start": StreamFixture.messageStart,
        "text_delta": StreamFixture.textDelta,
        "tool_use_start": StreamFixture.toolUseStart,
        "echo": StreamFixture.echo,
        "tool_result": StreamFixture.toolResult,
        "assistant_text": StreamFixture.assistantText,
        "assistant_tool_use": StreamFixture.assistantToolUse,
        "assistant_auth_failure": StreamFixture.assistantAuthFailure,
        "rate_limit_warning": StreamFixture.rateLimitWarning,
        "rate_limit_rejected": StreamFixture.rateLimitRejected,
        "control_response": StreamFixture.controlResponse,
        "control_request": StreamFixture.controlRequestFromCLI,
        "result_ok": StreamFixture.resultSuccess,
        "result_interrupted": StreamFixture.resultInterrupted,
        "result_not_logged_in": StreamFixture.resultNotLoggedIn,
        "result_rate_limited": StreamFixture.resultRateLimited,
        "result_overloaded": StreamFixture.resultOverloaded,
        "result_failed": StreamFixture.resultFailed
    ]

    /// One launcher shared by every test. The first run of a newly written executable costs a few
    /// hundred milliseconds on a Mac with security scanning, and those scans queue up when tests run
    /// in parallel, which would make every timing in these tests depend on how many ran at once.
    /// The launcher itself never changes; it finds its test by its working directory (the `meeting`
    /// folder inside the test's root) and sources that test's script, which is a plain read.
    private static let sharedLauncher: URL = {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("taskbar-tests-fake-claude", isDirectory: true)
        let url = directory.appendingPathComponent("claude")
        let source = """
        #!/bin/bash
        D=$(pwd -P)
        . "${D%/meeting}/script.sh"
        """
        if (try? String(contentsOf: url, encoding: .utf8)) != source {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? Data(source.utf8).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return url
    }()

    init(handler: String) throws {
        root = try TemporaryDirectory()
        let fileManager = FileManager.default
        meeting = root.url.appendingPathComponent("meeting", isDirectory: true)
        projects = root.url.appendingPathComponent("projects", isDirectory: true)
        executable = Self.sharedLauncher
        for directory in ["meeting", "projects", "log", "fx"] {
            try fileManager.createDirectory(
                at: root.url.appendingPathComponent(directory, isDirectory: true), withIntermediateDirectories: true
            )
        }
        for (name, line) in Self.fixtures {
            try Data((line + "\n").utf8).write(to: root.url.appendingPathComponent("fx/\(name)"))
        }

        // Where the real CLI would save the session. Created up front so the script needs no mkdir.
        let projectFolder = projects.appendingPathComponent(TranscriptLocator.encodedProjectName(for: meeting.path))
        try fileManager.createDirectory(at: projectFolder, withIntermediateDirectories: true)
        let script = #"""
        D='\#(root.url.path)'
        SESSION='\#(sessionID)'
        PDIR='\#(projectFolder.path)'
        echo $$ >> "$D/log/pids"
        { printf 'SPAWN'; for a in "$@"; do printf '\t%s' "$a"; done; printf '\n'; } >> "$D/log/spawns"
        pwd >> "$D/log/cwd"
        printf '%s|%s\n' "$MAX_THINKING_TOKENS" "$CLAUDE_CODE_DISABLE_CLAUDE_MDS" >> "$D/log/env"
        SPAWN_N=0
        while read -r _; do SPAWN_N=$((SPAWN_N+1)); done < "$D/log/spawns"
        UUID=''
        TEXT=''
        USERS=0
        persist() { echo '{"type":"user"}' >> "$PDIR/$SESSION.jsonl"; }
        set_uuid() { local rest=${1##*\"uuid\":\"}; UUID=${rest%%\"*}; }
        emit() { local t; read -r t < "$D/fx/$1"; t=${t//__UUID__/$UUID}; t=${t//__TEXT__/$TEXT}; printf '%s\n' "$t"; }
        emit_with() { TEXT="$2"; emit "$1"; }
        note() { echo "$1" >> "$D/log/order"; }
        is_control() { case "$1" in *'"control_request"'*) return 0;; esac; return 1; }
        is_user() { case "$1" in *'"type":"user"'*) return 0;; esac; return 1; }
        reply() {
          persist
          emit init; emit status; emit message_start
          emit_with text_delta "$1"
          emit echo
          emit_with assistant_text "$1"
          emit_with result_ok "$1"; note RESULT
        }
        begin_slow() {
          persist
          emit init; emit message_start
          emit_with text_delta "partial"
          emit echo
        }
        answer_interrupt() { emit control_response; emit result_interrupted; note RESULT; }
        \#(handler)
        while IFS= read -r line; do
          printf '%s\n' "$line" >> "$D/log/stdin"
          if is_control "$line"; then note CONTROL; elif is_user "$line"; then USERS=$((USERS+1)); note USER; fi
          handle "$line"
        done
        """#
        try Data(script.utf8).write(to: root.url.appendingPathComponent("script.sh"))
    }

    func session(
        model: String? = "haiku",
        profile: ClaudeSessionArguments.Profile = .live,
        tools: [String] = ["Read", "Grep", "Glob"],
        firstEventTimeout: TimeInterval = 10,
        turnTimeout: TimeInterval? = nil,
        interruptGrace: TimeInterval = 1.5,
        shutdownTimeout: TimeInterval = 3,
        terminationGrace: TimeInterval = 2
    ) -> ClaudeStreamSession {
        ClaudeStreamSession(configuration: ClaudeStreamSession.Configuration(
            executable: executable,
            workingDirectory: meeting,
            projectsDirectory: projects,
            sessionID: sessionID,
            sessionName: "Test meeting",
            model: model,
            systemPrompt: "SYSTEM PROMPT",
            tools: tools,
            profile: profile,
            firstEventTimeout: firstEventTimeout,
            turnTimeout: turnTimeout,
            interruptGrace: interruptGrace,
            shutdownTimeout: shutdownTimeout,
            terminationGrace: terminationGrace
        ))
    }

    // MARK: Logs

    func lines(_ name: String) -> [String] {
        let text = (try? String(contentsOf: root.url.appendingPathComponent("log/\(name)"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    /// The arguments of every start, in order.
    var spawns: [[String]] {
        lines("spawns").map { Array($0.split(separator: "\t", omittingEmptySubsequences: false).dropFirst().map(String.init)) }
    }

    var pids: [Int32] { lines("pids").compactMap { Int32($0) } }

    /// The identifiers of the user messages received, in order.
    var userUUIDs: [String] {
        lines("stdin")
            .filter { $0.contains(#""type":"user""#) }
            .compactMap { line in
                guard let range = line.range(of: #""uuid":"[^"]*""#, options: .regularExpression) else { return nil }
                return String(line[range].dropFirst(8).dropLast())
            }
    }

    var order: [String] { lines("order") }

    func cleanUp(_ session: ClaudeStreamSession? = nil) {
        session?.terminateNow()
        for pid in pids { kill(pid, SIGKILL) }
        root.remove()
    }

    static func isGone(_ pid: Int32) -> Bool { kill(pid, 0) != 0 }

    // MARK: Handlers

    /// Answers every message with the same text.
    static func answering(_ text: String) -> String {
        """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          reply "\(text)"
        }
        """
    }
}

/// Collects a turn's events as they arrive, so a test can act in the middle of a turn.
actor StreamRecorder {
    private(set) var events: [ClaudeTurnEvent] = []
    private(set) var error: ClaudeSessionError?
    private(set) var isFinished = false
    private var task: Task<Void, Never>?

    init() {}

    func record(_ stream: AsyncThrowingStream<ClaudeTurnEvent, Error>) {
        task = Task {
            do {
                for try await event in stream { events.append(event) }
            } catch {
                self.error = error as? ClaudeSessionError ?? .failed("unexpected error: \(error)")
            }
            isFinished = true
        }
    }

    func stopListening() { task?.cancel() }

    func waitUntilFinished(timeout: TimeInterval = 20) async -> Bool {
        await eventually(timeout: timeout) { await self.isFinished }
    }

    func waitFor(_ event: ClaudeTurnEvent, timeout: TimeInterval = 20) async -> Bool {
        await eventually(timeout: timeout) { await self.events.contains(event) }
    }

    var finalResult: ClaudeTurnResult? {
        for case .finished(let result) in events { return result }
        return nil
    }
}

private func send(_ text: String, on session: ClaudeStreamSession) async -> StreamRecorder {
    let recorder = StreamRecorder()
    await recorder.record(await session.send(blocks: [.text(text)]))
    return recorder
}

/// Sends one message and waits for the stream to end.
private func run(_ text: String = "question", on session: ClaudeStreamSession) async -> (events: [ClaudeTurnEvent], error: ClaudeSessionError?) {
    let recorder = await send(text, on: session)
    let finished = await recorder.waitUntilFinished()
    #expect(finished, "the turn never ended")
    return (await recorder.events, await recorder.error)
}

@Suite("Claude stream session")
struct ClaudeStreamSessionTests {
    // MARK: A normal turn

    @Test func aTurnStreamsTextAndFinishes() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          persist
          emit init; emit status; emit message_start
          emit_with text_delta "Hello "; emit_with text_delta "world"
          emit echo
          emit_with assistant_text "Hello world"
          emit_with result_ok "Hello world"; note RESULT
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        #expect(outcome.error == nil)
        #expect(outcome.events.count == 4)
        #expect(Array(outcome.events.prefix(3)) == [.text("Hello "), .text("Hello world"), .acknowledged])
        guard case .finished(let result) = outcome.events.last else {
            Issue.record("the turn did not finish")
            return
        }
        #expect(result.text == "Hello world")
        #expect(result.usage.inputTokens == 2757)
        #expect(result.usage.outputTokens == 53)

        let initialization = await session.lastInitialization
        #expect(initialization?.model == "claude-haiku-4-5-20251001")
        #expect(initialization?.cliVersion == "2.1.133")
    }

    @Test func theFirstSpawnCreatesTheSessionInTheMeetingFolderWithTheLiveSettings() async throws {
        let fake = try FakeClaude(handler: FakeClaude.answering("ok"))
        let session = fake.session(profile: .live)
        defer { fake.cleanUp(session) }

        _ = await run(on: session)
        let spawn = try #require(fake.spawns.first)
        func value(after flag: String) -> String? {
            spawn.firstIndex(of: flag).flatMap { spawn.indices.contains($0 + 1) ? spawn[$0 + 1] : nil }
        }
        #expect(value(after: "--session-id") == fake.sessionID)
        #expect(value(after: "-n") == "Test meeting")
        #expect(value(after: "--model") == "haiku")
        #expect(value(after: "--tools") == "Read,Grep,Glob")
        #expect(!spawn.contains("--resume"))
        #expect(spawn.contains("--replay-user-messages"))

        let cwd = try #require(fake.lines("cwd").first)
        #expect(URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path == fake.meeting.resolvingSymlinksInPath().path)
        #expect(fake.lines("env") == ["0|1"])
    }

    @Test func theSummaryProfileKeepsThinkingOffToo() async throws {
        let fake = try FakeClaude(handler: FakeClaude.answering("ok"))
        let session = fake.session(profile: .summary)
        defer { fake.cleanUp(session) }

        _ = await run(on: session)
        // Thinking is capped to zero in the environment and switched off in the settings.
        #expect(fake.lines("env") == ["0|1"])
        let spawn = try #require(fake.spawns.first)
        #expect(spawn.last == #"{"disableAllHooks":true,"alwaysThinkingEnabled":false}"#)
    }

    @Test func aToolTurnStartsTheVisibleTextOverWithEachMessage() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          persist
          emit init; emit message_start
          emit_with text_delta "Let me check"
          emit tool_use_start
          emit echo
          emit assistant_tool_use
          emit tool_result
          emit status; emit message_start
          emit_with text_delta "The budget "; emit_with text_delta "is 42k"
          emit_with assistant_text "The budget is 42k"
          emit_with result_ok "The budget is 42k"; note RESULT
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        #expect(outcome.error == nil)
        // The second message's text replaces the first's instead of being appended to it.
        #expect(Array(outcome.events.dropLast()) == [
            .text("Let me check"),
            .activity("Looking for files"),
            .acknowledged,
            .text("The budget "),
            .text("The budget is 42k")
        ])
        guard case .finished(let result) = outcome.events.last else {
            Issue.record("the turn did not finish")
            return
        }
        #expect(result.text == "The budget is 42k")
    }

    @Test func aSuccessfulTurnWithoutAnEchoIsAcknowledgedJustBeforeItFinishes() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          persist
          emit init; emit message_start
          emit_with text_delta "fine"
          emit_with result_ok "fine"; note RESULT
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        #expect(outcome.error == nil)
        #expect(outcome.events.count == 3)
        #expect(outcome.events.first == .text("fine"))
        #expect(outcome.events.dropFirst().first == .acknowledged)
        if case .finished = outcome.events.last {} else { Issue.record("no finish") }
    }

    @Test func aRateLimitWarningIsPassedAlong() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          persist
          emit init; emit rate_limit_warning
          emit echo
          emit_with result_ok "done"; note RESULT
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        #expect(outcome.events.contains(.rateLimitWarning(resetsAt: Date(timeIntervalSince1970: 1_795_824_600))))
    }

    @Test func aSecondTurnReusesTheProcess() async throws {
        let fake = try FakeClaude(handler: FakeClaude.answering("again"))
        let session = fake.session()
        defer { fake.cleanUp(session) }

        #expect(await run("one", on: session).error == nil)
        #expect(await run("two", on: session).error == nil)
        #expect(fake.spawns.count == 1)
        #expect(fake.userUUIDs.count == 2)
        #expect(Set(fake.userUUIDs).count == 2)
        #expect(fake.order == ["USER", "RESULT", "USER", "RESULT"])
    }

    // MARK: Failures of the process

    @Test func deathBeforeTheEchoRespawnsWithResumeAndSendsTheSameMessageAgain() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          if [ "$SPAWN_N" -eq 1 ]; then persist; echo "crashed on purpose" >&2; exit 1; fi
          reply "recovered"
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        #expect(outcome.error == nil)
        if case .finished(let result) = outcome.events.last { #expect(result.text == "recovered") } else { Issue.record("no finish") }

        let spawns = fake.spawns
        try #require(spawns.count == 2)
        #expect(spawns[0].contains("--session-id"))
        #expect(spawns[1].contains("--resume"))
        #expect(!spawns[1].contains("--session-id"))
        // The CLI skips an identifier it has already seen, which is why the retry reuses it.
        let uuids = fake.userUUIDs
        #expect(uuids.count == 2)
        #expect(uuids.first == uuids.last)
    }

    @Test func aSecondDeathFailsTheTurnWithWhatTheProcessSaid() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          echo "nope, still broken" >&2
          exit 1
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        guard case .processFailed(let detail) = outcome.error else {
            Issue.record("expected processFailed, got \(String(describing: outcome.error))")
            return
        }
        #expect(detail.contains("nope, still broken"))
        #expect(fake.spawns.count == 2)
        #expect(await session.isRunning == false)
    }

    @Test func deathAfterTheEchoFailsTheTurnWithoutRetryAndTheNextSendRespawns() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          if [ "$SPAWN_N" -eq 1 ]; then
            persist; emit init; emit message_start; emit_with text_delta "half"; emit echo
            echo "went away" >&2; exit 1
          fi
          reply "back again"
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let first = await run(on: session)
        guard case .processFailed(let detail) = first.error else {
            Issue.record("expected processFailed")
            return
        }
        #expect(detail.contains("went away"))
        #expect(first.events.contains(.acknowledged))
        #expect(fake.spawns.count == 1)

        let second = await run(on: session)
        #expect(second.error == nil)
        try #require(fake.spawns.count == 2)
        #expect(fake.spawns[1].contains("--resume"))
    }

    @Test func aSilentProcessIsReplacedAndTheMessageSentAgain() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          if [ "$SPAWN_N" -eq 1 ]; then persist; return 0; fi
          reply "second wind"
        }
        """)
        let session = fake.session(firstEventTimeout: 1.5, terminationGrace: 0.5)
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        #expect(outcome.error == nil)
        let spawns = fake.spawns
        try #require(spawns.count == 2)
        #expect(spawns[1].contains("--resume"))
        let uuids = fake.userUUIDs
        #expect(uuids.count == 2 && uuids[0] == uuids[1])
        // The silent process was stopped, not left behind.
        let silent = try #require(fake.pids.first)
        #expect(await eventually { FakeClaude.isGone(silent) })
    }

    @Test func aProcessThatKeepsExitingStopsBeingRespawned() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          echo "crash $SPAWN_N" >&2
          exit 1
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        var failures: [ClaudeSessionError] = []
        for _ in 0..<4 {
            if let error = await run(on: session).error { failures.append(error) }
        }
        #expect(failures.count == 4)
        // One start plus three respawns, and nothing more however many messages follow.
        #expect(fake.spawns.count == 4)
        guard case .processFailed(let detail) = failures.last else {
            Issue.record("expected processFailed")
            return
        }
        #expect(detail.hasPrefix("Claude Code keeps exiting: "))
        #expect(detail.contains("crash 4"))

        // Starting again clears the budget.
        try await session.start()
        #expect(await eventually { fake.spawns.count == 5 })
    }

    // MARK: Failures the CLI reports

    @Test func aSignedOutCLIIsReportedAsNotLoggedIn() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          persist
          emit init
          emit result_not_logged_in; note RESULT
          echo "Not logged in" >&2
          exit 1
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        #expect(outcome.error == .notLoggedIn)
        // A reported error is final: no respawn, no retry.
        #expect(fake.spawns.count == 1)
        #expect(fake.userUUIDs.count == 1)
    }

    @Test func anAuthenticationFailureOnTheAssistantMessageIsNotLoggedInToo() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          persist
          emit init; emit echo; emit assistant_auth_failure
          emit result_failed; note RESULT
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        #expect(await run(on: session).error == .notLoggedIn)
    }

    @Test func aRejectedRateLimitIsReportedWithItsResetTime() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          persist
          emit init; emit rate_limit_rejected; emit echo
          emit result_rate_limited; note RESULT
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        #expect(await run(on: session).error == .rateLimited(resetsAt: Date(timeIntervalSince1970: 1_795_824_600)))
    }

    @Test func aRejectionIsRememberedEvenWhenTheResultCarriesNoStatus() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          persist
          emit init; emit rate_limit_rejected; emit echo
          emit result_failed; note RESULT
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        #expect(await run(on: session).error == .rateLimited(resetsAt: Date(timeIntervalSince1970: 1_795_824_600)))
    }

    @Test func serverErrorsAreReportedAsOverloaded() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          persist
          emit init; emit echo
          emit result_overloaded; note RESULT
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        #expect(await run(on: session).error == .overloaded)
    }

    @Test func anyOtherErrorResultCarriesItsText() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          persist
          emit init; emit echo
          emit result_failed; note RESULT
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        #expect(await run(on: session).error == .failed("Something specific went wrong"))
    }

    // MARK: Interrupts and timeouts

    @Test func anInterruptTheCLIAnswersEndsTheTurnAsInterruptedAndKeepsTheProcess() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          if is_control "$1"; then answer_interrupt; return 0; fi
          is_user "$1" || return 0
          set_uuid "$1"
          if [ "$USERS" -eq 1 ]; then begin_slow; else reply "after the interrupt"; fi
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let first = await send("long question", on: session)
        #expect(await first.waitFor(.text("partial")))
        await session.interrupt()
        #expect(await first.waitUntilFinished())
        #expect(await first.error == .interrupted)

        // Same process, ready for the next turn.
        let second = await run("short question", on: session)
        #expect(second.error == nil)
        #expect(fake.spawns.count == 1)
        #expect(fake.order == ["USER", "CONTROL", "RESULT", "USER", "RESULT"])
    }

    @Test func anInterruptTheCLIIgnoresStopsTheProcessAndTheNextSendRespawns() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_control "$1" && return 0
          is_user "$1" || return 0
          set_uuid "$1"
          if [ "$SPAWN_N" -eq 1 ]; then begin_slow; else reply "fresh process"; fi
        }
        """)
        let session = fake.session(interruptGrace: 0.5, terminationGrace: 0.5)
        defer { fake.cleanUp(session) }

        let first = await send("long question", on: session)
        #expect(await first.waitFor(.text("partial")))
        await session.interrupt()
        #expect(await first.waitUntilFinished())
        #expect(await first.error == .interrupted)

        let stopped = try #require(fake.pids.first)
        #expect(await eventually { FakeClaude.isGone(stopped) })
        #expect(await session.isRunning == false)

        let second = await run("next", on: session)
        #expect(second.error == nil)
        let spawns = fake.spawns
        try #require(spawns.count == 2)
        #expect(spawns[1].contains("--resume"))
    }

    @Test func sendingWhileATurnRunsInterruptsItAndNeverOverlapsTwoMessages() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          if is_control "$1"; then answer_interrupt; return 0; fi
          is_user "$1" || return 0
          set_uuid "$1"
          case "$1" in
            *SLOW*) begin_slow ;;
            *) reply "the fast answer" ;;
          esac
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let slow = await send("SLOW question", on: session)
        #expect(await slow.waitFor(.text("partial")))
        let fast = await send("FAST question", on: session)

        #expect(await fast.waitUntilFinished())
        #expect(await fast.error == nil)
        #expect(await fast.finalResult?.text == "the fast answer")
        #expect(await slow.waitUntilFinished())
        #expect(await slow.error == .interrupted)

        // The second message was written only after the first turn had closed with its result.
        #expect(fake.order == ["USER", "CONTROL", "RESULT", "USER", "RESULT"])
        #expect(fake.spawns.count == 1)
    }

    @Test func twoSendsInQuickSuccessionNeverPutTwoUserLinesInFrontOfOneResult() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          if is_control "$1"; then answer_interrupt; return 0; fi
          is_user "$1" || return 0
          set_uuid "$1"
          case "$1" in
            *SLOW*) begin_slow ;;
            *) reply "the last one wins" ;;
          esac
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        // No waiting in between: the first message may or may not have been written when the second arrives.
        let first = await send("SLOW question", on: session)
        let second = await send("FAST question", on: session)
        #expect(await second.waitUntilFinished())
        #expect(await first.waitUntilFinished())

        #expect(await second.error == nil)
        #expect(await second.finalResult?.text == "the last one wins")
        #expect(await first.error == .interrupted)

        // Whatever happened to the first, no user line was ever followed by another one.
        let order = fake.order
        for (current, next) in zip(order, order.dropFirst()) {
            #expect(!(current == "USER" && next == "USER"), "two user lines in a row: \(order)")
        }
        #expect(order.last == "RESULT")
    }

    @Test func anInterruptWithNothingRunningDoesNothing() async throws {
        let fake = try FakeClaude(handler: FakeClaude.answering("x"))
        let session = fake.session()
        defer { fake.cleanUp(session) }

        await session.interrupt()
        #expect(fake.spawns.isEmpty)
    }

    @Test func aTurnThatRunsTooLongIsInterruptedAndTimesOut() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          if is_control "$1"; then answer_interrupt; return 0; fi
          is_user "$1" || return 0
          set_uuid "$1"
          begin_slow
        }
        """)
        let session = fake.session(turnTimeout: 0.8)
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        #expect(outcome.error == .timedOut)
        #expect(outcome.events.contains(.text("partial")))
        #expect(fake.order == ["USER", "CONTROL", "RESULT"])
        #expect(fake.spawns.count == 1)
    }

    @Test func stoppingListeningInterruptsTheTurn() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          if is_control "$1"; then answer_interrupt; return 0; fi
          is_user "$1" || return 0
          set_uuid "$1"
          begin_slow
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let recorder = await send("question", on: session)
        #expect(await recorder.waitFor(.text("partial")))
        await recorder.stopListening()
        #expect(await eventually { fake.order.contains("CONTROL") })
    }

    // MARK: What the CLI says about itself

    @Test func aProcessThatReportsAnUnexpectedToolIsStopped() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          persist
          emit init_bash
          exec sleep 30
        }
        """)
        let session = fake.session(terminationGrace: 0.5)
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        guard case .processFailed(let detail) = outcome.error else {
            Issue.record("expected processFailed, got \(String(describing: outcome.error))")
            return
        }
        #expect(detail.contains("Bash"))
        #expect(await session.isRunning == false)
        let pid = try #require(fake.pids.first)
        #expect(await eventually { FakeClaude.isGone(pid) })
    }

    @Test func aProcessThatReportsAnMCPServerIsStopped() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          persist
          emit init_mcp
          exec sleep 30
        }
        """)
        let session = fake.session(terminationGrace: 0.5)
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        guard case .processFailed(let detail) = outcome.error else {
            Issue.record("expected processFailed")
            return
        }
        #expect(detail.contains("MCP"))
        let pid = try #require(fake.pids.first)
        #expect(await eventually { FakeClaude.isGone(pid) })
    }

    @Test func webSearchIsAcceptedOnlyWhenItWasAskedFor() async throws {
        let handler = """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          persist
          emit init_web
          emit echo
          emit_with result_ok "searched"; note RESULT
        }
        """

        let allowed = try FakeClaude(handler: handler)
        let allowedSession = allowed.session(tools: ["Read", "Grep", "Glob", "WebSearch"])
        defer { allowed.cleanUp(allowedSession) }
        #expect(await run(on: allowedSession).error == nil)

        let notAllowed = try FakeClaude(handler: handler)
        let notAllowedSession = notAllowed.session(tools: ["Read", "Grep", "Glob"], terminationGrace: 0.5)
        defer { notAllowed.cleanUp(notAllowedSession) }
        guard case .processFailed(let detail) = await run(on: notAllowedSession).error else {
            Issue.record("a tool that was not asked for should have been refused")
            return
        }
        #expect(detail.contains("WebSearch"))
    }

    @Test func theCLIsOwnRequestsAreDenied() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          persist
          emit init; emit control_request; emit echo
          emit_with result_ok "carried on"; note RESULT
        }
        """)
        let session = fake.session()
        defer { fake.cleanUp(session) }

        let outcome = await run(on: session)
        #expect(outcome.error == nil)
        let denied = await eventually {
            fake.lines("stdin").contains { $0.contains(#""type":"control_response""#) && $0.contains(#""request_id":"req-9""#) && $0.contains(#""subtype":"error""#) }
        }
        #expect(denied)
    }

    // MARK: Ownership and shutdown

    @Test func theProcessIsRegisteredAsOwnedWhileItLivesAndReleasedAfter() async throws {
        let fake = try FakeClaude(handler: FakeClaude.answering("hi"))
        let session = fake.session()
        defer { fake.cleanUp(session) }

        _ = await run(on: session)
        let pid = try #require(fake.pids.first)
        #expect(OwnedProcesses.contains(pid))

        await session.shutdown()
        #expect(await eventually { !OwnedProcesses.contains(pid) })
    }

    @Test func shutdownLeavesNoChildBehind() async throws {
        let fake = try FakeClaude(handler: FakeClaude.answering("hi"))
        let session = fake.session()
        defer { fake.cleanUp(session) }

        _ = await run(on: session)
        let pid = try #require(fake.pids.first)
        #expect(!FakeClaude.isGone(pid))

        await session.shutdown()
        #expect(FakeClaude.isGone(pid))
        #expect(await session.isRunning == false)
    }

    @Test func shutdownStopsAProcessThatIgnoresTheEndOfItsInput() async throws {
        // Never reads its input and ignores SIGTERM as well (the setting survives exec), so only
        // the final kill can end it.
        let fake = try FakeClaude(handler: """
        trap '' TERM
        exec sleep 60
        """)
        let session = fake.session(shutdownTimeout: 0.4, terminationGrace: 0.4)
        defer { fake.cleanUp(session) }

        try await session.start()
        let pid = try #require(await eventually { !fake.pids.isEmpty } ? fake.pids.first : nil)
        #expect(!FakeClaude.isGone(pid))

        await session.shutdown()
        #expect(await eventually { FakeClaude.isGone(pid) })
    }

    @Test func droppingTheSessionStopsItsProcess() async throws {
        let fake = try FakeClaude(handler: FakeClaude.answering("hi"))
        var session: ClaudeStreamSession? = fake.session(terminationGrace: 0.5)
        defer { fake.cleanUp(session) }

        try await session?.start()
        let pid = try #require(await eventually { !fake.pids.isEmpty } ? fake.pids.first : nil)
        #expect(!FakeClaude.isGone(pid))

        // Nobody can shut it down any more, so the session's deinit has to.
        session = nil
        #expect(await eventually { FakeClaude.isGone(pid) })
    }

    @Test func startSpawnsWithoutWaitingForAMessageAndASendThenReusesIt() async throws {
        let fake = try FakeClaude(handler: FakeClaude.answering("hi"))
        let session = fake.session()
        defer { fake.cleanUp(session) }

        try await session.start()
        #expect(await session.isRunning)
        _ = await run(on: session)
        #expect(fake.spawns.count == 1)
    }

    @Test func aLaunchFailureIsAProcessFailure() async throws {
        let session = ClaudeStreamSession(configuration: ClaudeStreamSession.Configuration(
            executable: URL(fileURLWithPath: "/nonexistent/claude"),
            workingDirectory: FileManager.default.temporaryDirectory,
            projectsDirectory: FileManager.default.temporaryDirectory,
            sessionID: UUID().uuidString.lowercased(),
            sessionName: "x",
            model: "haiku",
            systemPrompt: "S",
            tools: [],
            profile: .live
        ))
        await #expect(throws: ClaudeSessionError.self) { try await session.start() }
        let outcome = await run(on: session)
        guard case .processFailed = outcome.error else {
            Issue.record("expected processFailed")
            return
        }
    }

    @Test func errorsDescribeThemselvesForTheUser() {
        #expect(ClaudeSessionError.notLoggedIn.errorDescription?.contains("/login") == true)
        #expect(ClaudeSessionError.rateLimited(resetsAt: nil).errorDescription?.contains("limit") == true)
        #expect(ClaudeSessionError.processFailed("boom").errorDescription?.contains("boom") == true)
        #expect(ClaudeSessionError.failed("exactly this").errorDescription == "exactly this")
        #expect(ClaudeSessionError.timedOut.errorDescription?.isEmpty == false)
    }
}
