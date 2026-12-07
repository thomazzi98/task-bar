import Foundation

/// What a turn cost, as the CLI reports it in its `result` event.
public struct ClaudeTurnUsage: Sendable, Equatable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    public var costUSD: Double?

    public static let zero = ClaudeTurnUsage()

    public init(
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0,
        costUSD: Double? = nil
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.costUSD = costUSD
    }
}

/// The `result` event: the end of one turn, successful or not.
public struct ClaudeTurnResult: Sendable, Equatable {
    public var isError: Bool
    public var subtype: String
    /// The final text. For a failed turn that carries none, the CLI's own error messages.
    public var text: String?
    public var usage: ClaudeTurnUsage
    public var apiErrorStatus: Int?
    public var terminalReason: String?
    /// Tools the model asked for and the permission mode refused.
    public var deniedTools: [String]

    public init(
        isError: Bool,
        subtype: String,
        text: String? = nil,
        usage: ClaudeTurnUsage = .zero,
        apiErrorStatus: Int? = nil,
        terminalReason: String? = nil,
        deniedTools: [String] = []
    ) {
        self.isError = isError
        self.subtype = subtype
        self.text = text
        self.usage = usage
        self.apiErrorStatus = apiErrorStatus
        self.terminalReason = terminalReason
        self.deniedTools = deniedTools
    }
}

/// One line of the Claude Code CLI's `stream-json` output, reduced to what the app acts on.
public enum ClaudeStreamEvent: Sendable, Equatable {
    case initialized(sessionID: String, model: String?, tools: [String], mcpServers: [String], cliVersion: String?)
    case status(String)
    /// The CLI echoing our message back. Only an echo flagged as a replay counts: tool results and
    /// the synthetic "request interrupted" note also arrive as `user` events.
    case userEcho(uuid: String)
    case messageStarted
    case textDelta(String)
    case toolUseStarted(name: String)
    /// A finished assistant message: its text blocks joined, empty when it has none.
    case assistantMessage(text: String, error: String?)
    case rateLimit(status: String, resetsAt: Date?)
    case apiRetry(attempt: Int?, maximum: Int?)
    case compacting
    case controlResponse(requestID: String, succeeded: Bool)
    /// A request from the CLI to us. Nothing here is meant to answer one, so the session denies it.
    case controlRequest(requestID: String)
    case result(ClaudeTurnResult)
    case ignored
}

/// Reads the CLI's output tolerantly: its format is not a documented contract, so anything that
/// does not look as expected is `.ignored` instead of an error.
public enum ClaudeStreamParser {
    public static func parse(_ line: Data) -> ClaudeStreamEvent {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let type = object["type"] as? String
        else { return .ignored }

        // A sub-agent's messages are not the answer to what the user asked.
        if let parent = object["parent_tool_use_id"], !(parent is NSNull) { return .ignored }

        switch type {
        case "system": return system(object)
        case "stream_event": return streamEvent(object["event"] as? [String: Any])
        case "user": return user(object)
        case "assistant": return assistant(object)
        case "rate_limit_event": return rateLimit(object["rate_limit_info"] as? [String: Any])
        case "control_response": return controlResponse(object["response"] as? [String: Any])
        case "control_request":
            guard let id = object["request_id"] as? String else { return .ignored }
            return .controlRequest(requestID: id)
        case "result": return result(object)
        default: return .ignored
        }
    }

    // MARK: Event kinds

    private static func system(_ object: [String: Any]) -> ClaudeStreamEvent {
        switch object["subtype"] as? String {
        case "init":
            // Servers appear as plain names or as objects with a name, depending on the version.
            let servers = (object["mcp_servers"] as? [Any] ?? []).compactMap { entry -> String? in
                if let name = entry as? String { return name }
                return (entry as? [String: Any])?["name"] as? String
            }
            return .initialized(
                sessionID: object["session_id"] as? String ?? "",
                model: object["model"] as? String,
                tools: (object["tools"] as? [Any] ?? []).compactMap { $0 as? String },
                mcpServers: servers,
                cliVersion: object["claude_code_version"] as? String
            )
        case "status":
            guard let status = object["status"] as? String else { return .ignored }
            return status == "compacting" ? .compacting : .status(status)
        case "compact_boundary":
            return .compacting
        case "api_retry":
            return .apiRetry(attempt: integer(object["attempt"]), maximum: integer(object["max_retries"]))
        default:
            return .ignored
        }
    }

    private static func streamEvent(_ event: [String: Any]?) -> ClaudeStreamEvent {
        guard let event else { return .ignored }
        switch event["type"] as? String {
        case "message_start":
            return .messageStarted
        case "content_block_start":
            guard let block = event["content_block"] as? [String: Any],
                  block["type"] as? String == "tool_use",
                  let name = block["name"] as? String
            else { return .ignored }
            return .toolUseStarted(name: name)
        case "content_block_delta":
            guard let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String
            else { return .ignored }
            return .textDelta(text)
        default:
            return .ignored
        }
    }

    private static func user(_ object: [String: Any]) -> ClaudeStreamEvent {
        guard object["isReplay"] as? Bool == true, let uuid = object["uuid"] as? String else { return .ignored }
        return .userEcho(uuid: uuid)
    }

    private static func assistant(_ object: [String: Any]) -> ClaudeStreamEvent {
        let message = object["message"] as? [String: Any]
        let blocks = message?["content"] as? [[String: Any]] ?? []
        let text = blocks
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        return .assistantMessage(text: text, error: object["error"] as? String)
    }

    private static func rateLimit(_ info: [String: Any]?) -> ClaudeStreamEvent {
        guard let status = info?["status"] as? String else { return .ignored }
        let resetsAt = (info?["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        return .rateLimit(status: status, resetsAt: resetsAt)
    }

    private static func controlResponse(_ response: [String: Any]?) -> ClaudeStreamEvent {
        guard let id = response?["request_id"] as? String else { return .ignored }
        return .controlResponse(requestID: id, succeeded: response?["subtype"] as? String == "success")
    }

    private static func result(_ object: [String: Any]) -> ClaudeStreamEvent {
        let subtype = object["subtype"] as? String ?? ""
        let isError = object["is_error"] as? Bool ?? (subtype != "success")

        var text = object["result"] as? String
        // A turn that fails before it starts (resuming a session that does not exist) has no
        // `result`, only a list of messages.
        if text == nil, isError {
            let messages = (object["errors"] as? [Any] ?? []).compactMap { $0 as? String }
            if !messages.isEmpty { text = messages.joined(separator: "\n") }
        }

        let usage = object["usage"] as? [String: Any]
        let denied = (object["permission_denials"] as? [[String: Any]] ?? []).compactMap { $0["tool_name"] as? String }
        return .result(ClaudeTurnResult(
            isError: isError,
            subtype: subtype,
            text: text,
            usage: ClaudeTurnUsage(
                inputTokens: integer(usage?["input_tokens"]) ?? 0,
                outputTokens: integer(usage?["output_tokens"]) ?? 0,
                cacheReadTokens: integer(usage?["cache_read_input_tokens"]) ?? 0,
                cacheWriteTokens: integer(usage?["cache_creation_input_tokens"]) ?? 0,
                costUSD: (object["total_cost_usd"] as? NSNumber)?.doubleValue
            ),
            apiErrorStatus: integer(object["api_error_status"]),
            terminalReason: object["terminal_reason"] as? String,
            deniedTools: denied
        ))
    }

    private static func integer(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }
}

/// The lines we write to the CLI's standard input.
public enum ClaudeTurnInput {
    public enum Block: Sendable, Equatable {
        case text(String)
        case image(data: Data, mediaType: String)
    }

    /// A user message. The `uuid` is what the CLI echoes back to acknowledge it, and what makes
    /// sending the same message twice harmless: the CLI skips a uuid it has already seen.
    public static func userMessage(uuid: String, blocks: [Block]) -> Data {
        let content: [[String: Any]] = blocks.map { block in
            switch block {
            case .text(let text):
                return ["type": "text", "text": text]
            case .image(let data, let mediaType):
                return [
                    "type": "image",
                    "source": ["type": "base64", "media_type": mediaType, "data": data.base64EncodedString()]
                ]
            }
        }
        return encode([
            "type": "user",
            "uuid": uuid,
            "message": ["role": "user", "content": content]
        ])
    }

    public static func interrupt(requestID: String) -> Data {
        encode([
            "type": "control_request",
            "request_id": requestID,
            "request": ["subtype": "interrupt"]
        ])
    }

    /// Refuses a request from the CLI. The error form is valid for every kind of request, which
    /// the success form with a permission verdict is not.
    public static func denial(requestID: String) -> Data {
        encode([
            "type": "control_response",
            "response": [
                "subtype": "error",
                "request_id": requestID,
                "error": "This app does not handle requests from Claude Code."
            ]
        ])
    }

    /// Compact JSON with sorted keys, so the same input always gives the same bytes. JSON escapes
    /// every newline inside a string, so the result is always a single line.
    private static func encode(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }
}
