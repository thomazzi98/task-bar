import Darwin
import Foundation
import Testing
@testable import TaskBarCore

@Suite("Process identity")
struct ProcessIdentityTests {
    /// A child that sleeps, which the test ends itself.
    private func spawn(_ command: String = "/bin/sleep", _ arguments: [String] = ["300"]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        try process.run()
        return process
    }

    @Test func aRunningProcessHasAnIdentityAndStopsHavingOneWhenItEnds() async throws {
        let process = try spawn()
        defer { process.terminate() }
        let identity = try #require(ProcessIdentity(processIdentifier: process.processIdentifier))
        #expect(identity.isRunning)
        #expect(identity.send(SIGTERM))
        #expect(await eventually(timeout: 5) { !identity.isRunning })
        // Once it has ended nothing is sent, whatever the number.
        #expect(!identity.send(SIGKILL))
    }

    @Test func thereIsNoIdentityForNobodyForInitForThisProcessOrForAnEndedOne() async throws {
        #expect(ProcessIdentity(processIdentifier: 0) == nil)
        #expect(ProcessIdentity(processIdentifier: 1) == nil)
        #expect(ProcessIdentity(processIdentifier: -5) == nil)
        #expect(ProcessIdentity(processIdentifier: getpid()) == nil)

        let process = try spawn("/usr/bin/true", [])
        process.waitUntilExit()
        let pid = process.processIdentifier
        #expect(await eventually(timeout: 5) { ProcessIdentity(processIdentifier: pid) == nil })
    }

    @Test func aRecycledNumberIsNotTheProcessThatWasMeant() async throws {
        let stranger = try spawn()
        defer { stranger.terminate() }
        // What an identity taken from an earlier process of the same number would look like.
        let stale = ProcessIdentity(processIdentifier: stranger.processIdentifier, startSeconds: 1, startMicroseconds: 1)
        #expect(!stale.isRunning)
        #expect(!stale.send(SIGKILL))
        #expect(stranger.isRunning)
        #expect(await stale.forceStop(after: 0.1) == .exited)
        #expect(stranger.isRunning)
    }

    @Test func aProcessThatEndsWithinTheGraceIsNotKilled() async throws {
        let process = try spawn("/bin/sleep", ["0.2"])
        defer { process.terminate() }
        let identity = try #require(ProcessIdentity(processIdentifier: process.processIdentifier))
        #expect(await identity.forceStop(after: 5) == .exited)
        process.waitUntilExit()
        #expect(process.terminationReason == .exit)
        #expect(process.terminationStatus == 0)
    }

    @Test func aProcessThatIgnoresTheRequestIsKilledAfterTheGrace() async throws {
        let process = try spawn("/bin/sh", ["-c", "trap '' TERM; exec sleep 300"])
        defer { process.terminate() }
        // The shell has to reach `exec` before the ignored signal is inherited by `sleep`.
        try await Task.sleep(for: .milliseconds(300))
        let identity = try #require(ProcessIdentity(processIdentifier: process.processIdentifier))
        identity.send(SIGTERM)
        try await Task.sleep(for: .milliseconds(200))
        #expect(identity.isRunning)

        let started = ContinuousClock.now
        #expect(await identity.forceStop(after: 0.4) == .killed)
        #expect(ContinuousClock.now - started >= .milliseconds(350))
        process.waitUntilExit()
        #expect(process.terminationReason == .uncaughtSignal)
        #expect(process.terminationStatus == SIGKILL)
    }

    @Test func theBlockingFormKillsToo() throws {
        let process = try spawn("/bin/sh", ["-c", "trap '' TERM; exec sleep 300"])
        defer { process.terminate() }
        Thread.sleep(forTimeInterval: 0.3)
        let identity = try #require(ProcessIdentity(processIdentifier: process.processIdentifier))
        identity.send(SIGTERM)
        #expect(identity.forceStopBlocking(after: 0.3) == .killed)
        process.waitUntilExit()
        #expect(process.terminationStatus == SIGKILL)
    }
}
