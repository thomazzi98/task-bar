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
