import Foundation
import Testing
@testable import TaskBarCore

/// Polls `condition` until it holds or `timeout` passes. Process tests use this instead of
/// fixed sleeps, so they neither race nor wait longer than they must.
func eventually(timeout: TimeInterval = 10, _ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await condition()
}

/// Gathers a process's output lines as they arrive, so a test can wait for a given count.
actor LineCollector {
    private(set) var lines: [String] = []
    private var task: Task<Void, Never>?

    init() {}

    func consume(_ stream: AsyncStream<Data>) {
        task = Task {
            for await line in stream { self.append(String(decoding: line, as: UTF8.self)) }
        }
    }

    private func append(_ line: String) { lines.append(line) }

    func waitForCount(_ count: Int, timeout: TimeInterval = 10) async -> [String] {
        _ = await eventually(timeout: timeout) { await self.lines.count >= count }
        return lines
    }
}

private func shell(_ script: String, environment: [String: String] = [:], directory: URL? = nil) -> StreamingProcess {
    StreamingProcess(
        executable: URL(fileURLWithPath: "/bin/sh"),
        arguments: ["-c", script],
        workingDirectory: directory,
        environment: environment
    )
}

@Suite("Line buffer")
struct LineBufferTests {
    private func strings(_ lines: [Data]) -> [String] {
        lines.map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func joinsALineSplitAcrossChunks() {
        var buffer = LineBuffer()
        #expect(buffer.append(Data("hel".utf8)).isEmpty)
        #expect(buffer.append(Data("lo wor".utf8)).isEmpty)
        #expect(strings(buffer.append(Data("ld\n".utf8))) == ["hello world"])
    }

    @Test func returnsSeveralLinesFromOneChunk() {
        var buffer = LineBuffer()
        #expect(strings(buffer.append(Data("one\ntwo\n\nthree\nfo".utf8))) == ["one", "two", "", "three"])
        #expect(strings(buffer.append(Data("ur\n".utf8))) == ["four"])
    }

    @Test func toleratesCRLF() {
        var buffer = LineBuffer()
        #expect(strings(buffer.append(Data("one\r\ntwo\r\n".utf8))) == ["one", "two"])
        // A carriage return alone, in the middle of a line, is content.
        #expect(strings(buffer.append(Data("a\rb\n".utf8))) == ["a\rb"])
    }

    @Test func flushReturnsTheUnterminatedTailOnce() {
        var buffer = LineBuffer()
        _ = buffer.append(Data("done\ntail".utf8))
        #expect(buffer.flush().map { String(decoding: $0, as: UTF8.self) } == "tail")
        #expect(buffer.flush() == nil)
        #expect(buffer.append(Data("next\n".utf8)).count == 1)
    }

    @Test func flushWithNothingPendingReturnsNil() {
        var buffer = LineBuffer()
        _ = buffer.append(Data("complete\n".utf8))
        #expect(buffer.flush() == nil)
    }

    @Test func aLargeLineArrivesWhole() {
        var buffer = LineBuffer()
        let line = String(repeating: "x", count: 300_000)
        let data = Data((line + "\n").utf8)
        var received: [Data] = []
        // 64 KB chunks, like a pipe delivers them.
        var offset = 0
        while offset < data.count {
            let end = min(offset + 65_536, data.count)
            received += buffer.append(data.subdata(in: offset..<end))
            offset = end
        }
        #expect(received.count == 1)
        #expect(received.first?.count == 300_000)
    }

    @Test func dropsALineBeyondTheLimitAndRecovers() {
        var buffer = LineBuffer(maximumLineLength: 10)
        // The oversized line is split over chunks, so the guard must keep discarding to its newline.
        #expect(buffer.append(Data("0123456".utf8)).isEmpty)
        #expect(buffer.append(Data("789abcdef".utf8)).isEmpty)
        #expect(strings(buffer.append(Data("ghij\nshort\n".utf8))) == ["short"])
        #expect(buffer.droppedLineCount == 1)

        // A line that fits exactly is kept; one that is oversized inside a single chunk is dropped.
        #expect(strings(buffer.append(Data("0123456789\n".utf8))) == ["0123456789"])
        #expect(strings(buffer.append(Data("01234567890\nok\n".utf8))) == ["ok"])
        #expect(buffer.droppedLineCount == 2)
    }

    @Test func aDroppedTailIsNotFlushed() {
        var buffer = LineBuffer(maximumLineLength: 4)
        _ = buffer.append(Data("too long for this".utf8))
        #expect(buffer.flush() == nil)
    }
}

@Suite("Streaming process")
struct StreamingProcessTests {
    @Test func echoesLinesBack() async throws {
        let process = shell(#"while IFS= read -r line; do echo "$line"; done"#)
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        let collector = LineCollector()
        await collector.consume(process.lines)

        try process.write(line: Data("first".utf8))
        try process.write(line: Data("second".utf8))
        #expect(await collector.waitForCount(2) == ["first", "second"])

        process.closeInput()
        let exit = await process.waitForExit()
        #expect(exit.status == 0)
        #expect(!exit.wasSignalled)
    }

    @Test func aTwoHundredKilobyteLineRoundTrips() async throws {
        let process = StreamingProcess(
            executable: URL(fileURLWithPath: "/bin/cat"), arguments: [], workingDirectory: nil
        )
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        let collector = LineCollector()
        await collector.consume(process.lines)

        let line = String(repeating: "abcdefghij", count: 20_000)
        try process.write(line: Data(line.utf8))
        try process.write(line: Data("after".utf8))
        let received = await collector.waitForCount(2)
        #expect(received.first == line)
        #expect(received.last == "after")
    }

    @Test func deliversAnUnterminatedLastLine() async throws {
        let process = shell("printf 'a\\nb'")
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        let collector = LineCollector()
        await collector.consume(process.lines)
        _ = await process.waitForExit()
        #expect(await collector.waitForCount(2) == ["a", "b"])
    }

    @Test func writingAfterTheChildExitedThrowsInsteadOfCrashing() async throws {
        let process = shell("exit 3")
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        let exit = await process.waitForExit()
        #expect(exit.status == 3)

        #expect(throws: StreamingProcessError.notRunning) {
            try process.write(line: Data("anyone there?".utf8))
        }
    }

    @Test func aBrokenPipeIsAnErrorNotASignal() async throws {
        // The child closes its input but keeps running, so the exit has not been observed yet and
        // the write itself meets the closed pipe. Without F_SETNOSIGPIPE this would kill the test run.
        let process = shell("exec 0<&-; sleep 30")
        defer { process.terminate(gracePeriod: 0) }
        try process.start()

        var failure: Error?
        for _ in 0..<100 where failure == nil {
            do {
                try process.write(line: Data("ping".utf8))
            } catch {
                failure = error
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(failure as? StreamingProcessError == .writeFailed(EPIPE))
    }

    @Test func writingAfterCloseInputThrows() async throws {
        let process = shell("cat >/dev/null")
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        process.closeInput()
        #expect(throws: StreamingProcessError.notRunning) {
            try process.write(line: Data("late".utf8))
        }
    }

    @Test func aWriteToAChildThatNeverReadsGivesUp() async throws {
        let process = StreamingProcess(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "exec sleep 30"],
            workingDirectory: nil,
            writeStallTimeout: 0.5
        )
        defer { process.terminate(gracePeriod: 0) }
        try process.start()

        // Far more than a pipe holds, so the write has to wait for a reader that never comes.
        let big = Data(repeating: UInt8(ascii: "x"), count: 1_000_000)
        #expect(throws: StreamingProcessError.writeStalled) {
            try process.write(line: big)
        }
    }

    @Test func closingInputEndsAChildThatReadsUntilEndOfFile() async throws {
        let process = StreamingProcess(
            executable: URL(fileURLWithPath: "/bin/cat"), arguments: [], workingDirectory: nil
        )
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        process.closeInput()
        let exit = await process.waitForExit(timeout: 10)
        #expect(exit?.status == 0)
    }

    @Test func terminateEscalatesOnAChildThatIgnoresSIGTERM() async throws {
        // Ignored signals survive exec, so the sleep itself ignores SIGTERM and no orphan is left.
        let process = shell("trap '' TERM; echo ready; exec sleep 30")
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        // The shell says when its trap is installed: on a busy machine a fixed wait is too short,
        // and a signal that arrives before the trap ends the child by SIGTERM.
        var iterator = process.lines.makeAsyncIterator()
        _ = await iterator.next()

        process.terminate(gracePeriod: 0.5)
        process.terminate(gracePeriod: 0.5)  // idempotent
        let exit = await process.waitForExit(timeout: 10)
        #expect(exit?.wasSignalled == true)
        #expect(exit?.status == SIGKILL)
    }

    @Test func terminateStopsAChildThatCooperates() async throws {
        let process = shell("exec sleep 30")
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        process.terminate()
        let exit = await process.waitForExit(timeout: 10)
        #expect(exit?.wasSignalled == true)
        #expect(exit?.status == SIGTERM)
    }

    @Test func aMissingExecutableFailsToLaunch() async {
        let process = StreamingProcess(
            executable: URL(fileURLWithPath: "/nonexistent/claude"), arguments: [], workingDirectory: nil
        )
        #expect(throws: ProcessRunnerError.self) { try process.start() }
        // Nothing is left waiting on a process that never ran.
        #expect(await process.waitForExit(timeout: 5)?.status == -1)
        var iterator = process.lines.makeAsyncIterator()
        #expect(await iterator.next() == nil)
    }

    @Test func capturesTheStandardErrorTailAndExitStatus() async throws {
        let process = shell("echo first problem >&2; echo 'last problem' >&2; exit 7")
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        let exit = await process.waitForExit()
        #expect(exit.status == 7)
        #expect(exit.standardErrorTail == "first problem\nlast problem")
    }

    @Test func keepsOnlyTheEndOfALongStandardError() async throws {
        // 12 KB of filler and then a marker: only the last 4 KB survive.
        let process = shell("i=0; while [ $i -lt 1200 ]; do echo 0123456789 >&2; i=$((i+1)); done; echo THE-END >&2")
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        let exit = await process.waitForExit()
        #expect(exit.standardErrorTail.count <= StreamingProcess.standardErrorTailLimit)
        #expect(exit.standardErrorTail.hasSuffix("THE-END"))
    }

    @Test func runsInTheWorkingDirectoryWithAMergedEnvironment() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let process = shell("pwd -P; echo \"$TASKBAR_TEST_VALUE\"; echo \"$HOME\"", environment: ["TASKBAR_TEST_VALUE": "merged"], directory: temp.url)
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        let collector = LineCollector()
        await collector.consume(process.lines)
        _ = await process.waitForExit()

        let lines = await collector.waitForCount(3)
        #expect(lines.first.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
            == temp.url.resolvingSymlinksInPath().path)
        #expect(lines.dropFirst().first == "merged")
        // Inherited variables are still there.
        #expect(lines.last == ProcessInfo.processInfo.environment["HOME"])
    }

    @Test func reportsTheIdentifierOnlyOnceStarted() async throws {
        let process = shell("exit 0")
        defer { process.terminate(gracePeriod: 0) }
        #expect(process.processIdentifier == nil)
        try process.start()
        #expect(process.processIdentifier.map { $0 > 0 } == true)
        _ = await process.waitForExit()
    }

    @Test func aGrandchildHoldingTheOutputOpenDoesNotHoldBackTheExit() async throws {
        // The background sleep inherits the output pipe and outlives the shell. The exit must still
        // be reported after the drain grace period instead of after 30 seconds.
        let process = StreamingProcess(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "sleep 30 & echo $!; exit 0"],
            workingDirectory: nil,
            drainGracePeriod: 0.5
        )
        defer { process.terminate(gracePeriod: 0) }
        try process.start()
        let collector = LineCollector()
        await collector.consume(process.lines)
        let grandchild = Int32((await collector.waitForCount(1)).first ?? "")
        defer { if let grandchild { kill(grandchild, SIGKILL) } }

        let exit = await process.waitForExit(timeout: 10)
        #expect(exit?.status == 0)
        #expect(grandchild != nil)
    }
}
