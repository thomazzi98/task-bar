import Foundation
import Testing
@testable import TaskBarCore

/// Changing the model during a meeting: the old process ends, and a new session object over the same
/// conversation starts with `--resume` and the new `--model`. These run the real session and agent
/// against the fake CLI; `MeetingSession` only strings the same calls together.
@Suite("Changing the model mid-conversation")
struct ModelSwitchTests {
    private func agent(over session: ClaudeStreamSession) -> MeetingAgent {
        MeetingAgent(runner: session, spokenLanguage: "English", answerLanguage: "English")
    }

    /// Runs one request through the agent and returns how it ended.
    private func ask(_ agent: MeetingAgent) async -> (answer: String, error: ClaudeSessionError?) {
        var answer = ""
        do {
            for try await event in await agent.ask(MeetingAgentRequest(action: .explain)) {
                if case .finished(let text, _, _, _) = event { answer = text }
            }
            return (answer, nil)
        } catch {
            return (answer, error as? ClaudeSessionError)
        }
    }

    private func value(after flag: String, in spawn: [String]) -> String? {
        spawn.firstIndex(of: flag).flatMap { spawn.indices.contains($0 + 1) ? spawn[$0 + 1] : nil }
    }

    @Test func aNewSessionResumesTheConversationWithTheNewModel() async throws {
        let fake = try FakeClaude(handler: FakeClaude.answering("heard you"))
        let first = fake.session(model: "claude-haiku-5-5")
        let second = fake.session(model: "claude-sonnet-5-5")
        defer { fake.cleanUp(second) }

        let before = agent(over: first)
        #expect(await ask(before).answer == "heard you")
        await before.retire()

        let after = agent(over: second)
        // The context is already in the conversation, so the new agent does not send it again.
        await after.markContextSent()
        #expect(await ask(after).answer == "heard you")

        let spawns = fake.spawns
        try #require(spawns.count == 2)
        #expect(value(after: "--model", in: spawns[0]) == "claude-haiku-5-5")
        #expect(spawns[0].contains("--session-id"))
        #expect(value(after: "--model", in: spawns[1]) == "claude-sonnet-5-5")
        #expect(value(after: "--resume", in: spawns[1]) == fake.sessionID)
        #expect(!spawns[1].contains("--session-id"))
        #expect(fake.userUUIDs.count == 2)

        // The first process is gone, so two processes never write one conversation.
        let firstPID = try #require(fake.pids.first)
        #expect(await eventually { FakeClaude.isGone(firstPID) })
    }

    @Test func retiringInTheMiddleOfAnAnswerInterruptsItBeforeTheProcessEnds() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          if is_control "$1"; then answer_interrupt; return 0; fi
          is_user "$1" || return 0
          set_uuid "$1"
          if [ "$SPAWN_N" -eq 1 ]; then begin_slow; else reply "answered by the new model"; fi
        }
        """)
        let first = fake.session(model: "claude-haiku-5-5")
        let second = fake.session(model: "claude-opus-5-5")
        defer { fake.cleanUp(second) }

        let before = agent(over: first)
        let streaming = Task { await ask(before) }
        #expect(await eventually { fake.order.contains("USER") })
        // Let the partial text through, so the turn is really streaming when it is stopped.
        try await Task.sleep(for: .milliseconds(300))
        await before.retire()

        // The CLI was asked to stop the answer; only then did its process end.
        #expect(fake.order == ["USER", "CONTROL", "RESULT"])
        #expect(await streaming.value.error == .interrupted)
        let firstPID = try #require(fake.pids.first)
        #expect(await eventually { FakeClaude.isGone(firstPID) })

        let after = agent(over: second)
        await after.markContextSent()
        #expect(await ask(after).answer == "answered by the new model")
        let spawns = fake.spawns
        try #require(spawns.count == 2)
        #expect(value(after: "--model", in: spawns[1]) == "claude-opus-5-5")
        #expect(spawns[1].contains("--resume"))
    }

    @Test func aModelTheCLIRejectsFailsTheTurnWithItsMessageAndAnotherModelCarriesOn() async throws {
        let fake = try FakeClaude(handler: """
        handle() {
          is_user "$1" || return 0
          set_uuid "$1"
          if [ "$SPAWN_N" -eq 1 ]; then
            persist
            emit init; emit echo
            emit result_failed; note RESULT
          else
            reply "back to normal"
          fi
        }
        """)
        let rejected = fake.session(model: "claude-nonexistent-9")
        let working = fake.session(model: "claude-sonnet-5-5")
        defer { fake.cleanUp(working) }

        let bad = agent(over: rejected)
        let failure = await ask(bad)
        // The message the CLI gave reaches the caller as it is, and the turn does not hang.
        #expect(failure.error == .failed("Something specific went wrong"))
        await bad.retire()

        let good = agent(over: working)
        await good.markContextSent()
        #expect(await ask(good).answer == "back to normal")
        #expect(fake.spawns.count == 2)
    }

    @Test func claudeCodesDefaultStartsTheProcessWithoutAModelFlag() async throws {
        let fake = try FakeClaude(handler: FakeClaude.answering("ok"))
        let session = fake.session(model: nil)
        defer { fake.cleanUp(session) }

        #expect(await ask(agent(over: session)).answer == "ok")
        let spawn = try #require(fake.spawns.first)
        #expect(!spawn.contains("--model"))
        #expect(spawn.contains("--system-prompt"))
    }
}
