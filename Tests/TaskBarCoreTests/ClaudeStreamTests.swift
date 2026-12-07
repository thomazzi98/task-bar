import Foundation
import Testing
@testable import TaskBarCore

/// Lines of the Claude Code CLI's `stream-json` output, taken from captures of real sessions
/// (CLI 2.1.133) with long fields trimmed. `__UUID__` and `__TEXT__` mark what the fake CLI fills in.
enum StreamFixture {
    static let sessionID = "e3368851-77f4-4318-a49a-fb264a17d442"

    static let initialized = #"{"type":"system","subtype":"init","cwd":"/tmp/meeting","session_id":"e3368851-77f4-4318-a49a-fb264a17d442","tools":["Glob","Grep","Read"],"mcp_servers":[],"model":"claude-haiku-4-5-20251001","permissionMode":"dontAsk","claude_code_version":"2.1.133","uuid":"a2d4863f-6357-495f-ae19-a6dd5cca46dc"}"#
    static let status = #"{"type":"system","subtype":"status","status":"requesting","uuid":"5afc03da-f9b7-46c5-bfa6-6b836f67e76c","session_id":"e3368851-77f4-4318-a49a-fb264a17d442"}"#
    static let messageStart = #"{"type":"stream_event","event":{"type":"message_start","message":{"model":"claude-haiku-4-5-20251001","id":"msg_011ChU3N3x5npGPEFhTW67mo","type":"message","role":"assistant","content":[],"stop_reason":null,"usage":{"input_tokens":2757,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":4}}},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"e8cb6725-8235-4c19-b9b5-78d1d2b6c6a9","ttft_ms":583}"#
    static let thinkingStart = #"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"4744abe4-b6c4-452a-a61e-7f4278c62961"}"#
    static let thinkingDelta = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"The user is asking"}},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"e3b4bb14-747e-48cb-913b-aba2634e2322"}"#
    static let signatureDelta = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"Et0DCtABCBQYAipAdboM..."}},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"b0f1a1a2-0000-4000-8000-000000000001"}"#
    static let textBlockStart = #"{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"eebf37a4-04f6-4b17-8b9b-fc3f32cbcbee"}"#
    static let textDelta = #"{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"__TEXT__"}},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"e002d861-d1ba-454d-a07b-64f1bbbf9546"}"#
    static let toolUseStart = #"{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_01XfJfa7VCjb5DyZYcn6Ds2c","name":"Glob","input":{},"caller":{"type":"direct"}}},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"ec862dfc-5658-4296-a075-3ccd9a0144a1"}"#
    static let inputJSONDelta = #"{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"patte"}},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"9f8d48a5-1144-47a0-a01f-cd0a7775455e"}"#
    static let blockStop = #"{"type":"stream_event","event":{"type":"content_block_stop","index":1},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"5aa87280-bed1-4cd7-9c10-3d621feb4088"}"#
    static let messageDelta = #"{"type":"stream_event","event":{"type":"message_delta","delta":{"stop_reason":"end_turn","stop_sequence":null},"usage":{"input_tokens":2757,"output_tokens":53}},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"fc930ca3-69b8-4bcd-87f8-23f0bf5be788"}"#
    static let messageStop = #"{"type":"stream_event","event":{"type":"message_stop"},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"1e57fd4e-4c88-4493-be98-11bc4d72d57d"}"#

    /// The echo of our message. A real one carries the message back; the identifier is what matters.
    static let echo = #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"Remember the codeword MANGO. Reply with the single word READY."}]},"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","parent_tool_use_id":null,"uuid":"__UUID__","timestamp":"2026-11-27T20:11:22.151Z","isReplay":true}"#
    static let toolResult = #"{"type":"user","message":{"role":"user","content":[{"tool_use_id":"toolu_01XfJfa7VCjb5DyZYcn6Ds2c","type":"tool_result","content":"notes.txt"}]},"parent_tool_use_id":null,"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","uuid":"723415a1-24bf-4e7e-a420-5443c2567d5c","timestamp":"2026-11-27T20:11:26.028Z","tool_use_result":{"filenames":["notes.txt"],"durationMs":15,"numFiles":1,"truncated":false}}"#
    static let interruptedNote = #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]},"parent_tool_use_id":null,"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","uuid":"1ed3e4ca-4c4c-4731-b207-0e539f3b3ab6","timestamp":"2026-11-27T20:11:39.833Z"}"#

    static let assistantThinking = #"{"type":"assistant","message":{"model":"claude-haiku-4-5-20251001","id":"msg_011ChU3N3x5npGPEFhTW67mo","type":"message","role":"assistant","content":[{"type":"thinking","thinking":"The user is asking me to remember the codeword...","signature":"Et0DCtABCBQYAipAdboM..."}],"stop_reason":null},"parent_tool_use_id":null,"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","uuid":"9acdbcaf-01fa-488d-aa93-8038a90a8a28"}"#
    static let assistantText = #"{"type":"assistant","message":{"model":"claude-haiku-4-5-20251001","id":"msg_011ChU3N3x5npGPEFhTW67mo","type":"message","role":"assistant","content":[{"type":"text","text":"__TEXT__"}],"stop_reason":null},"parent_tool_use_id":null,"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","uuid":"3ae1fc5b-3f87-43a1-9236-e4294f38b196"}"#
    static let assistantToolUse = #"{"type":"assistant","message":{"model":"claude-haiku-4-5-20251001","id":"msg_011ChU3N7uy414wZXKXmr1w4","type":"message","role":"assistant","content":[{"type":"tool_use","id":"toolu_01XfJfa7VCjb5DyZYcn6Ds2c","name":"Glob","input":{"pattern":"notes.txt"},"caller":{"type":"direct"}}],"stop_reason":null},"parent_tool_use_id":null,"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","uuid":"b5b0e7a3-9d4b-4d3e-a5a1-0e1f0f6b8c11"}"#
    static let assistantAuthFailure = #"{"type":"assistant","message":{"model":"<synthetic>","id":"msg_synthetic","type":"message","role":"assistant","content":[{"type":"text","text":"Invalid API key"}]},"error":"authentication_failed","parent_tool_use_id":null,"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","uuid":"b5b0e7a3-9d4b-4d3e-a5a1-0e1f0f6b8c12"}"#

    static let rateLimitAllowed = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","resetsAt":1795824600,"rateLimitType":"five_hour","overageStatus":"rejected","overageDisabledReason":"org_level_disabled","isUsingOverage":false},"uuid":"bae099c2-a99e-4d5c-874f-ca705918f71c","session_id":"e3368851-77f4-4318-a49a-fb264a17d442"}"#
    static let rateLimitWarning = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed_warning","resetsAt":1795824600,"rateLimitType":"five_hour"},"uuid":"bae099c2-a99e-4d5c-874f-ca705918f71d","session_id":"e3368851-77f4-4318-a49a-fb264a17d442"}"#
    static let rateLimitRejected = #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1795824600,"rateLimitType":"five_hour"},"uuid":"bae099c2-a99e-4d5c-874f-ca705918f71e","session_id":"e3368851-77f4-4318-a49a-fb264a17d442"}"#
    static let controlResponse = #"{"type":"control_response","response":{"subtype":"success","request_id":"req-31a5824f"}}"#

    static let resultSuccess = #"{"type":"result","subtype":"success","is_error":false,"api_error_status":null,"duration_ms":1027,"duration_api_ms":1009,"num_turns":1,"result":"__TEXT__","stop_reason":"end_turn","session_id":"e3368851-77f4-4318-a49a-fb264a17d442","total_cost_usd":0.003022,"usage":{"input_tokens":2757,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":53,"server_tool_use":{"web_search_requests":0,"web_fetch_requests":0},"service_tier":"standard"},"permission_denials":[],"terminal_reason":"completed","uuid":"a4fca263-cd88-421f-8cf9-c2e84d187ec0"}"#
    static let resultWithDenial = #"{"type":"result","subtype":"success","is_error":false,"api_error_status":null,"duration_ms":5144,"duration_api_ms":17097,"num_turns":2,"result":"CANNOT","stop_reason":"end_turn","session_id":"e3368851-77f4-4318-a49a-fb264a17d442","total_cost_usd":0.03346075,"usage":{"input_tokens":18,"cache_creation_input_tokens":4659,"cache_read_input_tokens":4180,"output_tokens":448},"permission_denials":[{"tool_name":"Grep","tool_use_id":"toolu_013CGGaQkr55ng3V5GBfve6G","tool_input":{"pattern":".","path":"/etc/hosts","output_mode":"content","head_limit":1}}],"terminal_reason":"completed","uuid":"dbd75e16-ffda-43bb-81cd-bdc790bef378"}"#
    static let resultInterrupted = #"{"type":"result","subtype":"error_during_execution","duration_ms":520,"duration_api_ms":17097,"is_error":true,"num_turns":2,"stop_reason":null,"session_id":"e3368851-77f4-4318-a49a-fb264a17d442","total_cost_usd":0.03346075,"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0},"permission_denials":[],"terminal_reason":"aborted_streaming","uuid":"84d9b4f3-1f01-420e-9be6-943350ef4b00","errors":["[ede_diagnostic] result_type=user last_content_type=n/a stop_reason=null"]}"#
    /// Resuming a session that never had a turn: no `result` text, only `errors`.
    static let resultResumeWithoutConversation = #"{"type":"result","subtype":"error_during_execution","duration_ms":0,"duration_api_ms":0,"is_error":true,"num_turns":0,"stop_reason":null,"session_id":"06a9be4b-7885-4e3c-ae26-e715c58f3b3b","total_cost_usd":0,"usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0},"permission_denials":[],"uuid":"2610c0cc-2661-4bfa-9da3-39c205a9700c","errors":["No conversation found with session ID: 3b77a31b-2d9d-4d15-b9b0-07f3a96c9f57"]}"#
    /// Not signed in: a "successful" subtype that is an error, then the process exits 1.
    static let resultNotLoggedIn = #"{"type":"result","subtype":"success","is_error":true,"api_error_status":null,"duration_ms":10,"num_turns":1,"result":"Not logged in · Please run /login","session_id":"e3368851-77f4-4318-a49a-fb264a17d442","total_cost_usd":0,"usage":{"input_tokens":0,"output_tokens":0},"permission_denials":[],"terminal_reason":"completed","uuid":"2f8a0b0e-5a4f-4c6e-8f33-7d1f0f0d8a01"}"#
    static let resultRateLimited = #"{"type":"result","subtype":"success","is_error":true,"api_error_status":429,"duration_ms":10,"num_turns":1,"result":"Claude AI usage limit reached","session_id":"e3368851-77f4-4318-a49a-fb264a17d442","total_cost_usd":0,"usage":{"input_tokens":0,"output_tokens":0},"permission_denials":[],"uuid":"2f8a0b0e-5a4f-4c6e-8f33-7d1f0f0d8a02"}"#
    static let resultOverloaded = #"{"type":"result","subtype":"success","is_error":true,"api_error_status":529,"duration_ms":10,"num_turns":1,"result":"API Error: Overloaded","session_id":"e3368851-77f4-4318-a49a-fb264a17d442","total_cost_usd":0,"usage":{"input_tokens":0,"output_tokens":0},"permission_denials":[],"uuid":"2f8a0b0e-5a4f-4c6e-8f33-7d1f0f0d8a03"}"#
    static let resultFailed = #"{"type":"result","subtype":"error_during_execution","is_error":true,"api_error_status":null,"duration_ms":10,"num_turns":1,"result":"Something specific went wrong","session_id":"e3368851-77f4-4318-a49a-fb264a17d442","total_cost_usd":0,"usage":{"input_tokens":0,"output_tokens":0},"permission_denials":[],"uuid":"2f8a0b0e-5a4f-4c6e-8f33-7d1f0f0d8a04"}"#

    /// `init` with a tool the app never allows, and with an MCP server.
    static let initializedWithBash = #"{"type":"system","subtype":"init","cwd":"/tmp/meeting","session_id":"e3368851-77f4-4318-a49a-fb264a17d442","tools":["Bash","Glob","Grep","Read"],"mcp_servers":[],"model":"claude-haiku-4-5-20251001","permissionMode":"dontAsk","claude_code_version":"2.1.133","uuid":"a2d4863f-6357-495f-ae19-a6dd5cca46dc"}"#
    static let initializedWithMCP = #"{"type":"system","subtype":"init","cwd":"/tmp/meeting","session_id":"e3368851-77f4-4318-a49a-fb264a17d442","tools":["Glob","Grep","Read"],"mcp_servers":[{"name":"files","status":"connected"}],"model":"claude-haiku-4-5-20251001","permissionMode":"dontAsk","claude_code_version":"2.1.133","uuid":"a2d4863f-6357-495f-ae19-a6dd5cca46dc"}"#
    static let initializedWithWebSearch = #"{"type":"system","subtype":"init","cwd":"/tmp/meeting","session_id":"e3368851-77f4-4318-a49a-fb264a17d442","tools":["Glob","Grep","Read","WebSearch"],"mcp_servers":[],"model":"claude-haiku-4-5-20251001","permissionMode":"dontAsk","claude_code_version":"2.1.133","uuid":"a2d4863f-6357-495f-ae19-a6dd5cca46dc"}"#
    static let controlRequestFromCLI = #"{"type":"control_request","request_id":"req-9","request":{"subtype":"can_use_tool","tool_name":"Bash"}}"#

    static func data(_ line: String) -> Data { Data(line.utf8) }
}

@Suite("Claude stream parser")
struct ClaudeStreamParserTests {
    private func parse(_ line: String) -> ClaudeStreamEvent {
        ClaudeStreamParser.parse(StreamFixture.data(line))
    }

    private func filled(_ template: String, text: String = "", uuid: String = "") -> String {
        template.replacingOccurrences(of: "__TEXT__", with: text).replacingOccurrences(of: "__UUID__", with: uuid)
    }

    @Test func readsTheInitEvent() {
        #expect(parse(StreamFixture.initialized) == .initialized(
            sessionID: StreamFixture.sessionID,
            model: "claude-haiku-4-5-20251001",
            tools: ["Glob", "Grep", "Read"],
            mcpServers: [],
            cliVersion: "2.1.133"
        ))
    }

    @Test func readsMCPServersWhetherNamesOrObjects() {
        #expect(parse(StreamFixture.initializedWithMCP) == .initialized(
            sessionID: StreamFixture.sessionID,
            model: "claude-haiku-4-5-20251001",
            tools: ["Glob", "Grep", "Read"],
            mcpServers: ["files"],
            cliVersion: "2.1.133"
        ))
        let plain = #"{"type":"system","subtype":"init","session_id":"s","tools":[],"mcp_servers":["a","b"]}"#
        #expect(parse(plain) == .initialized(sessionID: "s", model: nil, tools: [], mcpServers: ["a", "b"], cliVersion: nil))
    }

    @Test func readsStatusAndCompaction() {
        #expect(parse(StreamFixture.status) == .status("requesting"))
        #expect(parse(#"{"type":"system","subtype":"status","status":"compacting"}"#) == .compacting)
        #expect(parse(#"{"type":"system","subtype":"compact_boundary","compact_metadata":{"trigger":"auto"}}"#) == .compacting)
        // A status that is cleared arrives as null.
        #expect(parse(#"{"type":"system","subtype":"status","status":null}"#) == .ignored)
    }

    @Test func readsAnAPIRetry() {
        let line = #"{"type":"system","subtype":"api_retry","attempt":2,"max_retries":10,"retry_delay_ms":1000,"error_status":529}"#
        #expect(parse(line) == .apiRetry(attempt: 2, maximum: 10))
        #expect(parse(#"{"type":"system","subtype":"api_retry"}"#) == .apiRetry(attempt: nil, maximum: nil))
    }

    @Test func readsStreamedTextAndToolCalls() {
        #expect(parse(StreamFixture.messageStart) == .messageStarted)
        #expect(parse(filled(StreamFixture.textDelta, text: "READY")) == .textDelta("READY"))
        #expect(parse(StreamFixture.toolUseStart) == .toolUseStarted(name: "Glob"))
    }

    @Test func textDeltasKeepEscapesAndUnicode() {
        let line = #"{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Olá \"mundo\"\nlinha 2 ✓ 🎉"}}}"#
        #expect(parse(line) == .textDelta("Olá \"mundo\"\nlinha 2 ✓ 🎉"))
    }

    @Test func everythingElseInTheStreamIsIgnored() {
        for line in [
            StreamFixture.thinkingStart, StreamFixture.thinkingDelta, StreamFixture.signatureDelta,
            StreamFixture.textBlockStart, StreamFixture.inputJSONDelta, StreamFixture.blockStop,
            StreamFixture.messageDelta, StreamFixture.messageStop
        ] {
            #expect(parse(line) == .ignored)
        }
    }

    @Test func readsTheEchoOfAMessage() {
        let uuid = "4d15f915-0014-4927-907b-cf6da65c10bb"
        #expect(parse(filled(StreamFixture.echo, uuid: uuid)) == .userEcho(uuid: uuid))
    }

    @Test func aToolResultIsNotAnEcho() {
        #expect(parse(StreamFixture.toolResult) == .ignored)
    }

    @Test func theInterruptedNoteIsNotAnEcho() {
        #expect(parse(StreamFixture.interruptedNote) == .ignored)
        // Even an event that names a uuid does not count unless it is flagged as a replay.
        let notReplay = filled(StreamFixture.echo, uuid: "u").replacingOccurrences(of: #""isReplay":true"#, with: #""isReplay":false"#)
        #expect(parse(notReplay) == .ignored)
    }

    @Test func readsAssistantMessages() {
        #expect(parse(filled(StreamFixture.assistantText, text: "READY")) == .assistantMessage(text: "READY", error: nil))
        #expect(parse(StreamFixture.assistantThinking) == .assistantMessage(text: "", error: nil))
        #expect(parse(StreamFixture.assistantToolUse) == .assistantMessage(text: "", error: nil))
        #expect(parse(StreamFixture.assistantAuthFailure)
            == .assistantMessage(text: "Invalid API key", error: "authentication_failed"))
        let two = #"{"type":"assistant","message":{"content":[{"type":"text","text":"one "},{"type":"thinking","thinking":"x"},{"type":"text","text":"two"}]}}"#
        #expect(parse(two) == .assistantMessage(text: "one two", error: nil))
    }

    @Test func readsRateLimitEvents() {
        let resetsAt = Date(timeIntervalSince1970: 1_795_824_600)
        #expect(parse(StreamFixture.rateLimitAllowed) == .rateLimit(status: "allowed", resetsAt: resetsAt))
        #expect(parse(StreamFixture.rateLimitWarning) == .rateLimit(status: "allowed_warning", resetsAt: resetsAt))
        #expect(parse(StreamFixture.rateLimitRejected) == .rateLimit(status: "rejected", resetsAt: resetsAt))
        #expect(parse(#"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected"}}"#)
            == .rateLimit(status: "rejected", resetsAt: nil))
    }

    @Test func readsControlTraffic() {
        #expect(parse(StreamFixture.controlResponse) == .controlResponse(requestID: "req-31a5824f", succeeded: true))
        #expect(parse(#"{"type":"control_response","response":{"subtype":"error","request_id":"r","error":"no"}}"#)
            == .controlResponse(requestID: "r", succeeded: false))
        #expect(parse(StreamFixture.controlRequestFromCLI) == .controlRequest(requestID: "req-9"))
    }

    @Test func readsASuccessfulResult() {
        #expect(parse(filled(StreamFixture.resultSuccess, text: "READY")) == .result(ClaudeTurnResult(
            isError: false,
            subtype: "success",
            text: "READY",
            usage: ClaudeTurnUsage(inputTokens: 2757, outputTokens: 53, cacheReadTokens: 0, cacheWriteTokens: 0, costUSD: 0.003022),
            apiErrorStatus: nil,
            terminalReason: "completed",
            deniedTools: []
        )))
    }

    @Test func readsCacheTokensAndDeniedTools() {
        guard case .result(let result) = parse(StreamFixture.resultWithDenial) else {
            Issue.record("not a result")
            return
        }
        #expect(!result.isError)
        #expect(result.usage.cacheReadTokens == 4180)
        #expect(result.usage.cacheWriteTokens == 4659)
        #expect(result.usage.inputTokens == 18)
        #expect(result.usage.outputTokens == 448)
        #expect(result.usage.costUSD == 0.03346075)
        #expect(result.deniedTools == ["Grep"])
    }

    @Test func readsAnInterruptedResult() {
        guard case .result(let result) = parse(StreamFixture.resultInterrupted) else {
            Issue.record("not a result")
            return
        }
        #expect(result.isError)
        #expect(result.subtype == "error_during_execution")
        #expect(result.terminalReason == "aborted_streaming")
    }

    @Test func readsErrorResultsThatCarryNoResultText() {
        guard case .result(let result) = parse(StreamFixture.resultResumeWithoutConversation) else {
            Issue.record("not a result")
            return
        }
        #expect(result.isError)
        #expect(result.text == "No conversation found with session ID: 3b77a31b-2d9d-4d15-b9b0-07f3a96c9f57")
    }

    @Test func readsAnErrorFlaggedSuccessSubtype() {
        guard case .result(let result) = parse(StreamFixture.resultNotLoggedIn) else {
            Issue.record("not a result")
            return
        }
        #expect(result.subtype == "success")
        #expect(result.isError)
        #expect(result.text == "Not logged in · Please run /login")

        guard case .result(let limited) = parse(StreamFixture.resultRateLimited) else {
            Issue.record("not a result")
            return
        }
        #expect(limited.apiErrorStatus == 429)
    }

    @Test func neverThrowsOnUnexpectedInput() {
        #expect(parse(#"{"type":"something_new","payload":{}}"#) == .ignored)
        #expect(parse(#"{"no_type":true}"#) == .ignored)
        #expect(parse("not json at all") == .ignored)
        #expect(parse(#"{"type":"stream_event","event":"#) == .ignored)
        #expect(parse("[1,2,3]") == .ignored)
        #expect(parse("") == .ignored)
        #expect(parse(#"{"type":"system"}"#) == .ignored)
        #expect(parse(#"{"type":"stream_event"}"#) == .ignored)
        #expect(ClaudeStreamParser.parse(Data([0xFF, 0xFE, 0x00])) == .ignored)
    }

    @Test func aSubAgentsMessagesAreIgnored() {
        let line = #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"inner"}},"parent_tool_use_id":"toolu_1"}"#
        #expect(parse(line) == .ignored)
    }
}

@Suite("Claude stream input")
struct ClaudeTurnInputTests {
    private func object(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func encodesATextMessageAsOneLine() throws {
        let data = ClaudeTurnInput.userMessage(uuid: "abc", blocks: [.text("Hi")])
        #expect(String(decoding: data, as: UTF8.self)
            == #"{"message":{"content":[{"text":"Hi","type":"text"}],"role":"user"},"type":"user","uuid":"abc"}"#)
    }

    @Test func aMultilineTextStaysOnOneLine() throws {
        let text = "line one\nline two\r\n\"quoted\" and a tab\t and 🎉"
        let data = ClaudeTurnInput.userMessage(uuid: "abc", blocks: [.text(text)])
        #expect(!data.contains(UInt8(ascii: "\n")))
        let message = try #require(try object(data)["message"] as? [String: Any])
        let content = try #require(message["content"] as? [[String: Any]])
        #expect(content.first?["text"] as? String == text)
    }

    @Test func encodesImagesAsBase64WithoutEscapingSlashes() throws {
        let image = Data([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        let data = ClaudeTurnInput.userMessage(
            uuid: "abc",
            blocks: [.text("before"), .image(data: image, mediaType: "image/jpeg"), .text("after")]
        )
        let line = String(decoding: data, as: UTF8.self)
        #expect(line.contains(#""data":"////////""#))
        #expect(!line.contains(#"\/"#))

        let message = try #require(try object(data)["message"] as? [String: Any])
        let content = try #require(message["content"] as? [[String: Any]])
        #expect(content.count == 3)
        #expect(content.map { $0["type"] as? String } == ["text", "image", "text"])
        let source = try #require(content[1]["source"] as? [String: Any])
        #expect(source["type"] as? String == "base64")
        #expect(source["media_type"] as? String == "image/jpeg")
        #expect(Data(base64Encoded: source["data"] as? String ?? "") == image)
    }

    @Test func encodesTheInterruptRequest() {
        let data = ClaudeTurnInput.interrupt(requestID: "req-1")
        #expect(String(decoding: data, as: UTF8.self)
            == #"{"request":{"subtype":"interrupt"},"request_id":"req-1","type":"control_request"}"#)
    }

    @Test func encodesADenialAsAnErrorResponse() throws {
        let value = try object(ClaudeTurnInput.denial(requestID: "req-9"))
        #expect(value["type"] as? String == "control_response")
        let response = try #require(value["response"] as? [String: Any])
        #expect(response["subtype"] as? String == "error")
        #expect(response["request_id"] as? String == "req-9")
        #expect((response["error"] as? String)?.isEmpty == false)
    }

    @Test func theEncodedEchoComesBackAsTheSameUUID() {
        // The encoded line is what the CLI replays; its identifier is what the session matches on.
        let data = ClaudeTurnInput.userMessage(uuid: "11111111-2222-3333-4444-555555555555", blocks: [.text("x")])
        let replay = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: #""type":"user","uuid""#, with: #""type":"user","isReplay":true,"uuid""#)
        #expect(ClaudeStreamParser.parse(Data(replay.utf8)) == .userEcho(uuid: "11111111-2222-3333-4444-555555555555"))
    }
}

@Suite("Claude session arguments")
struct ClaudeSessionArgumentsTests {
    private func arguments(
        model: String? = "haiku",
        tools: [String] = ["Read", "Grep", "Glob"],
        profile: ClaudeSessionArguments.Profile = .live,
        start: ClaudeSessionArguments.Start = .new(sessionID: "sid-1", name: "Weekly sync")
    ) -> ClaudeSessionArguments {
        ClaudeSessionArguments(model: model, systemPrompt: "SYSTEM", tools: tools, profile: profile, start: start)
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    @Test func buildsTheLiveCommandForANewSession() {
        #expect(arguments().arguments == [
            "--print", "--input-format", "stream-json", "--output-format", "stream-json",
            "--verbose", "--include-partial-messages", "--replay-user-messages",
            "--model", "haiku", "--effort", "low", "--system-prompt", "SYSTEM",
            "--tools", "Read,Grep,Glob", "--permission-mode", "dontAsk",
            "--session-id", "sid-1", "-n", "Weekly sync",
            "--disable-slash-commands", "--strict-mcp-config",
            "--settings", #"{"disableAllHooks":true,"alwaysThinkingEnabled":false}"#
        ])
    }

    @Test func eachProfileAsksForItsOwnEffort() {
        // The 5.5 models ignore the thinking switches; the effort is what keeps a live answer fast
        // and the summary from spending thousands of tokens on hidden thinking.
        for start in [ClaudeSessionArguments.Start.new(sessionID: "a", name: "b"), .resume(sessionID: "a")] {
            #expect(value(after: "--effort", in: arguments(profile: .live, start: start).arguments) == "low")
            #expect(value(after: "--effort", in: arguments(profile: .summary, start: start).arguments) == "medium")
        }
        // With Claude Code's own model choice it is still asked for: the flag does not depend on `--model`.
        #expect(value(after: "--effort", in: arguments(model: nil).arguments) == "low")
    }

    @Test func claudeCodesDefaultLeavesTheModelFlagOutAndChangesNothingElse() {
        let withModel = arguments(model: "haiku").arguments
        let without = arguments(model: nil).arguments
        #expect(!without.contains("--model"))
        #expect(without == withModel.filter { $0 != "--model" && $0 != "haiku" })
        // The rest of the command, system prompt included, stays exactly where it was.
        #expect(value(after: "--system-prompt", in: without) == "SYSTEM")
        #expect(value(after: "--tools", in: without) == "Read,Grep,Glob")
    }

    @Test func aFullModelNameGoesToTheCLIAsGiven() {
        for name in ["claude-sonnet-5-5", "claude-opus-4-6", "opus", "claude-opus-5-5[1m]"] {
            #expect(value(after: "--model", in: arguments(model: name).arguments) == name)
        }
        for start in [ClaudeSessionArguments.Start.new(sessionID: "a", name: "b"), .resume(sessionID: "a")] {
            #expect(value(after: "--model", in: arguments(model: "claude-haiku-5-5", start: start).arguments) == "claude-haiku-5-5")
        }
    }

    @Test func aResumedSessionNeverCarriesASessionID() {
        let command = arguments(start: .resume(sessionID: "sid-1")).arguments
        #expect(value(after: "--resume", in: command) == "sid-1")
        #expect(!command.contains("--session-id"))
        #expect(!command.contains("-n"))
    }

    @Test func neverPassesBothSessionIDAndResume() {
        for start in [ClaudeSessionArguments.Start.new(sessionID: "a", name: "b"), .resume(sessionID: "a")] {
            for profile in [ClaudeSessionArguments.Profile.live, .summary] {
                let command = arguments(profile: profile, start: start).arguments
                #expect(command.contains("--session-id") != command.contains("--resume"))
            }
        }
    }

    @Test func neverPassesTheFlagsThatBreakTheSession() {
        for start in [ClaudeSessionArguments.Start.new(sessionID: "a", name: "b"), .resume(sessionID: "a")] {
            for profile in [ClaudeSessionArguments.Profile.live, .summary] {
                let command = arguments(profile: profile, start: start).arguments
                for flag in ["--bare", "--no-session-persistence", "--allowedTools", "--add-dir"] {
                    #expect(!command.contains(flag))
                }
            }
        }
    }

    @Test func onlyReadingToolsCanReachTheCommandLine() {
        let command = arguments(tools: ["Bash", "Read", "Edit", "Write", "Grep", "mcp__files__read", "Glob", "Read", "WebSearch", "NotebookEdit"]).arguments
        #expect(value(after: "--tools", in: command) == "Read,Grep,Glob,WebSearch")

        // Nothing allowed left: an empty list, which means no tools at all.
        #expect(value(after: "--tools", in: arguments(tools: ["Bash", "Write"]).arguments) == "")
        #expect(ClaudeSessionArguments.allowedTools == ["Read", "Grep", "Glob", "WebSearch"])
    }

    @Test func hooksAndThinkingAreOffInEveryProfile() throws {
        // The thinking switches go to both profiles: earlier models honour them, the 5.5 ones
        // ignore them (CLI 2.1.332), and what differs between the profiles is only `--effort`.
        for profile in [ClaudeSessionArguments.Profile.live, .summary] {
            let command = arguments(profile: profile)
            #expect(value(after: "--settings", in: command.arguments) == #"{"disableAllHooks":true,"alwaysThinkingEnabled":false}"#)
            #expect(command.environment == ["CLAUDE_CODE_DISABLE_CLAUDE_MDS": "1", "MAX_THINKING_TOKENS": "0"])
        }
    }

    @Test func theHooksSettingStartsWithTheOneTheHeadlessCommandUses() {
        let headless = ClaudeCLI.arguments(model: "haiku", systemPrompt: "S", sessionID: "x")
        let proven = value(after: "--settings", in: headless)
        #expect(proven == #"{"disableAllHooks":true}"#)
        // The session setting is the same hooks key with the thinking switch added.
        #expect(arguments(profile: .summary).settings.hasPrefix(#"{"disableAllHooks":true,"#))
    }

    @Test func sanitisesTheSessionName() {
        #expect(ClaudeSessionArguments.sanitizedName("  Weekly\nsync\twith   Ana  ") == "Weekly sync with Ana")
        #expect(ClaudeSessionArguments.sanitizedName(String(repeating: "a", count: 200)).count == 80)
        // Cutting at 80 characters must not leave a trailing space.
        let cut = String(repeating: "a", count: 79) + " bbbb"
        #expect(ClaudeSessionArguments.sanitizedName(cut) == String(repeating: "a", count: 79))
        #expect(ClaudeSessionArguments.sanitizedName(" \n ") == "TaskBar meeting")

        let command = arguments(start: .new(sessionID: "sid", name: "Line one\nline two")).arguments
        #expect(value(after: "-n", in: command) == "Line one line two")
    }

    @Test func startsNewWhenNothingIsSavedAndResumesWhenSomethingIs() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let projects = temp.url.appendingPathComponent("projects")
        let cwd = "/Users/me/TaskBar Meetings/2026-11-27 Sync"
        let folder = projects.appendingPathComponent(TranscriptLocator.encodedProjectName(for: cwd))

        func mode() -> ClaudeSessionArguments.Start {
            ClaudeSessionArguments.startMode(sessionID: "sid-7", name: "Sync", cwd: cwd, projectsDirectory: projects)
        }

        #expect(mode() == .new(sessionID: "sid-7", name: "Sync"))

        // A file with nothing in it is not a conversation.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("sid-7.jsonl"))
        #expect(mode() == .new(sessionID: "sid-7", name: "Sync"))

        try Data("{\"type\":\"user\"}\n".utf8).write(to: folder.appendingPathComponent("sid-7.jsonl"))
        #expect(mode() == .resume(sessionID: "sid-7"))
    }

    @Test func findsASavedSessionUnderAnotherProjectFolder() throws {
        // The CLI may resolve the folder differently (a symlink), so the id is searched everywhere.
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let projects = temp.url.appendingPathComponent("projects")
        let other = projects.appendingPathComponent("-private-var-somewhere")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: other.appendingPathComponent("sid-8.jsonl"))

        #expect(ClaudeSessionArguments.startMode(sessionID: "sid-8", name: "x", cwd: "/var/somewhere", projectsDirectory: projects)
            == .resume(sessionID: "sid-8"))
    }
}

@Suite("Claude CLI locator override and owned processes")
struct ClaudeLocatorAndOwnershipTests {
    private func makeExecutable(at url: URL) throws {
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    @Test func theOverrideWinsOverTheCandidates() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let fileManager = FileManager.default
        let installed = temp.url.appendingPathComponent(".local/bin/claude")
        try fileManager.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try makeExecutable(at: installed)
        let fake = temp.url.appendingPathComponent("fake-claude")
        try makeExecutable(at: fake)

        let environment = [ClaudeCLILocator.overrideVariable: fake.path]
        #expect(ClaudeCLILocator.locate(home: temp.url, environment: environment)?.path == fake.path)
        #expect(ClaudeCLILocator.locate(home: temp.url, environment: [:])?.path == installed.path)
    }

    @Test func anOverrideThatIsNotAnExecutableFileIsIgnored() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let fileManager = FileManager.default
        let installed = temp.url.appendingPathComponent(".local/bin/claude")
        try fileManager.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try makeExecutable(at: installed)

        let plain = temp.url.appendingPathComponent("not-executable")
        try Data("x".utf8).write(to: plain)
        let folder = temp.url.appendingPathComponent("a-folder")
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        for value in [plain.path, folder.path, temp.url.appendingPathComponent("missing").path, ""] {
            let environment = [ClaudeCLILocator.overrideVariable: value]
            #expect(ClaudeCLILocator.locate(home: temp.url, environment: environment)?.path == installed.path)
        }
    }

    @Test func ownedProcessesAreTrackedByIdentifier() {
        let pid: Int32 = 2_000_000_011
        #expect(!OwnedProcesses.contains(pid))
        OwnedProcesses.insert(pid)
        #expect(OwnedProcesses.contains(pid))
        OwnedProcesses.remove(pid)
        #expect(!OwnedProcesses.contains(pid))
    }

    @Test func quittingSignalsTheProcessesStillOwnedAndNoOthers() {
        // Other tests run real child processes at the same time, so the signal is recorded here
        // and never sent.
        let live: Int32 = 2_000_000_012
        let ended: Int32 = 2_000_000_013
        OwnedProcesses.insert(live)
        OwnedProcesses.insert(ended)
        OwnedProcesses.remove(ended)
        var signalled: [Int32] = []
        OwnedProcesses.terminateAll { signalled.append($0) }
        OwnedProcesses.remove(live)
        #expect(signalled.contains(live))
        #expect(!signalled.contains(ended))
    }

    @Test func theAgentsScanHidesOwnedProcessesAndShowsThemAgainOnceReleased() async throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let paths = temp.paths
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: paths.claudeSessionsDirectory, withIntermediateDirectories: true)
        let ownedPID: Int32 = 2_000_000_021
        let userPID: Int32 = 2_000_000_022
        for (pid, session) in [(ownedPID, "owned-session"), (userPID, "user-session")] {
            let record: [String: Any] = ["pid": pid, "sessionId": session, "cwd": "/work/app", "kind": "interactive", "status": "idle"]
            try JSONSerialization.data(withJSONObject: record)
                .write(to: paths.claudeSessionsDirectory.appendingPathComponent("\(pid).json"))
        }
        let scanner = AgentScanner(paths: paths, isAlive: { _ in true })

        OwnedProcesses.insert(ownedPID)
        defer { OwnedProcesses.remove(ownedPID) }
        #expect(await scanner.scan().map(\.id) == ["user-session"])

        OwnedProcesses.remove(ownedPID)
        #expect(Set(await scanner.scan().map(\.id)) == ["owned-session", "user-session"])
    }
}
