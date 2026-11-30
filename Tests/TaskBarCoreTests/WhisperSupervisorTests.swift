import Foundation
import Testing
@testable import TaskBarCore

/// The server must never outlive the app. These run the supervisor around ordinary commands: the
/// server itself is not needed to see that a command it started is stopped when its parent goes.
@Suite("Whisper supervisor")
struct WhisperSupervisorTests {
    private func start(_ command: String, _ arguments: [String]) throws -> (process: StreamingProcess, lines: LineCollector) {
        let launch = WhisperServerProtocol.supervised(URL(fileURLWithPath: command), arguments: arguments)
        let process = StreamingProcess(executable: launch.executable, arguments: launch.arguments, workingDirectory: nil)
        let lines = LineCollector()
        try process.start()
        return (process, lines)
    }

    private func isAlive(_ pid: Int32) -> Bool {
        // A process that has exited but was not collected still answers; the child is the shell's,
        // and the shell collects it, so zero here is a live process.
        kill(pid, 0) == 0
    }

    private func childPID(of lines: LineCollector) async -> Int32? {
        let seen = await lines.waitForCount(1)
        return seen.first.flatMap(WhisperServerProtocol.processIdentifier(fromSupervisorLine:))
    }

    @Test func theSupervisorReportsTheCommandsOwnProcessId() async throws {
        let (process, lines) = try start("/bin/sleep", ["300"])
        defer { process.terminate(gracePeriod: 0.2) }
        await lines.consume(process.lines)
        let pid = try #require(await childPID(of: lines))
        #expect(pid != process.processIdentifier)
        #expect(isAlive(pid))
    }

    @Test func whenTheParentGoesTheCommandIsStopped() async throws {
        let (process, lines) = try start("/bin/sleep", ["300"])
        await lines.consume(process.lines)
        let pid = try #require(await childPID(of: lines))
        #expect(isAlive(pid))

        // What the system does when the app crashes: it closes every descriptor the app held, among
        // them the write end of the supervisor's standard input. Nothing else is done to the child.
        process.closeInput()

        let stopped = await eventually(timeout: 5) { !self.isAlive(pid) }
        #expect(stopped)
        let exit = await process.waitForExit(timeout: 5)
        #expect(exit != nil)
    }

    @Test func stoppingTheSupervisorStopsTheCommandToo() async throws {
        let (process, lines) = try start("/bin/sleep", ["300"])
        await lines.consume(process.lines)
        let pid = try #require(await childPID(of: lines))

        process.terminate(gracePeriod: 1)

        #expect(await eventually(timeout: 5) { !self.isAlive(pid) })
        #expect(await process.waitForExit(timeout: 5) != nil)
    }

    @Test func aCommandThatEndsByItselfEndsTheSupervisorWithItsStatus() async throws {
        let (process, lines) = try start("/bin/sh", ["-c", "exit 7"])
        await lines.consume(process.lines)
        let exit = try #require(await process.waitForExit(timeout: 5))
        #expect(exit.status == 7)
        #expect(!exit.wasSignalled)
    }

    @Test func aCommandThatIsKilledEndsTheSupervisorToo() async throws {
        let (process, lines) = try start("/bin/sleep", ["300"])
        await lines.consume(process.lines)
        let pid = try #require(await childPID(of: lines))
        kill(pid, SIGKILL)
        #expect(await process.waitForExit(timeout: 5) != nil)
    }

    @Test func argumentsWithSpacesReachTheCommandWhole() async throws {
        let (process, lines) = try start("/bin/echo", ["two words", "and $HOME untouched"])
        await lines.consume(process.lines)
        let seen = await lines.waitForCount(2)
        #expect(seen.count >= 2)
        #expect(seen[1] == "two words and $HOME untouched")
        _ = await process.waitForExit(timeout: 5)
    }

    /// A command that ignores the request to stop, as a server that is busy or wedged may.
    private static let ignoresTerm = ["-c", "trap '' TERM; exec sleep 300"]

    private func startIgnoringTerm() async throws -> (process: StreamingProcess, pid: Int32, identity: ProcessIdentity) {
        let (process, lines) = try start("/bin/sh", Self.ignoresTerm)
        await lines.consume(process.lines)
        let pid = try #require(await childPID(of: lines))
        // The shell has to reach `exec` before the ignored signal is inherited by `sleep`.
        try await Task.sleep(for: .milliseconds(300))
        let identity = try #require(ProcessIdentity(processIdentifier: pid))
        return (process, pid, identity)
    }

    @Test func theSupervisorAloneLeavesACommandThatIgnoresTheRequestRunning() async throws {
        // Why `stop` exists: the supervisor passes the signal on and exits without waiting, and
        // `StreamingProcess.terminate` escalates only against the supervisor.
        let (process, pid, identity) = try await startIgnoringTerm()
        defer { identity.send(SIGKILL) }

        process.terminate(gracePeriod: 0.3)
        #expect(await process.waitForExit(timeout: 5) != nil)
        try await Task.sleep(for: .milliseconds(700))
        #expect(isAlive(pid))
    }

    @Test func stoppingKillsACommandThatIgnoresTheRequestAndOnlyThatOne() async throws {
        let (process, pid, identity) = try await startIgnoringTerm()
        defer { identity.send(SIGKILL) }
        let bystander = try await startIgnoringTerm()
        defer { bystander.identity.send(SIGKILL) }

        let started = ContinuousClock.now
        let outcome = await WhisperServerProtocol.stop(supervisor: process, command: identity, grace: 0.5)

        #expect(outcome == .killed)
        #expect(await eventually(timeout: 5) { !self.isAlive(pid) })
        #expect(ContinuousClock.now - started >= .milliseconds(450))
        #expect(await process.waitForExit(timeout: 5) != nil)
        // Another server of the same kind, which TaskBar did not stop, is not touched.
        #expect(isAlive(bystander.pid))
    }

    @Test func stoppingACommandThatObeysIsQuickAndDoesNotKill() async throws {
        let (process, lines) = try start("/bin/sleep", ["300"])
        await lines.consume(process.lines)
        let pid = try #require(await childPID(of: lines))
        let identity = try #require(ProcessIdentity(processIdentifier: pid))

        let started = ContinuousClock.now
        let outcome = await WhisperServerProtocol.stop(supervisor: process, command: identity, grace: 5)

        #expect(outcome == .exited)
        #expect(await eventually(timeout: 5) { !self.isAlive(pid) })
        #expect(ContinuousClock.now - started < .seconds(3))
    }

    @Test func stoppingWithoutKnowingTheCommandStillStopsTheSupervisor() async throws {
        let (process, lines) = try start("/bin/sleep", ["300"])
        await lines.consume(process.lines)
        let pid = try #require(await childPID(of: lines))

        #expect(await WhisperServerProtocol.stop(supervisor: process, command: nil, grace: 1) == .exited)
        #expect(await eventually(timeout: 5) { !self.isAlive(pid) })
    }

    @Test func theBlockingStopKillsToo() async throws {
        let (process, pid, identity) = try await startIgnoringTerm()
        defer { identity.send(SIGKILL) }

        #expect(WhisperServerProtocol.stopBlocking(supervisor: process, command: identity, grace: 0.4) == .killed)
        #expect(await eventually(timeout: 5) { !self.isAlive(pid) })
    }

    @Test func theSupervisorLineIsParsedStrictly() {
        #expect(WhisperServerProtocol.processIdentifier(fromSupervisorLine: "pid 4242") == 4242)
        for bad in ["", "pid", "pid x", "pid 1", "pid 0", "pid -4", "4242", "pid 4242 extra", "listening on 8080"] {
            #expect(WhisperServerProtocol.processIdentifier(fromSupervisorLine: bad) == nil, "\(bad)")
        }
    }

    @Test func theScriptWaitsOnItsInputRatherThanPolling() {
        // The reader blocks in `read`; there is no loop and no sleep.
        let script = WhisperServerProtocol.supervisorScript
        #expect(script.contains("read -r"))
        #expect(!script.contains("sleep"))
        #expect(!script.contains("while"))
    }
}
