import Foundation

/// The command line and environment for a long-lived, streaming Claude Code process.
///
/// Every flag here was checked against the real CLI, and an unknown flag is fatal to it, so the
/// list is deliberately short. Four things are never passed: `--bare` (it ignores the user's
/// login), `--no-session-persistence` (the conversation has to be saved so it can be resumed),
/// `--allowedTools` and `--add-dir` (tools are limited with `--tools`, and the process can only
/// see its own folder).
public struct ClaudeSessionArguments: Sendable, Equatable {
    /// How the process is tuned for the job. Both profiles pass the same flags except `--effort`,
    /// and the summary's longer turn timeout is set in `ClaudeStreamSession.Configuration`.
    ///
    /// Thinking cannot be turned off on the 5.5 models in CLI 2.1.332, so what keeps a turn fast
    /// is the effort level. The switches that ask for thinking to be off (`MAX_THINKING_TOKENS`,
    /// `alwaysThinkingEnabled`) are still passed to both: earlier models honour them, and the 5.5
    /// ones ignore them without complaint.
    public enum Profile: Sendable, Equatable {
        /// Answers during a meeting, at `liveEffort`.
        case live
        /// The summary after a meeting, and the questions asked about it afterwards, at `summaryEffort`.
        case summary

        /// `--effort` for answers during a meeting. Without it a "What do I say" took about six
        /// seconds to its first word on Sonnet 5.5 (1.3 s with it, three runs in six at 4 to 9 s
        /// without), because the model thinks first. Every other family took the flag without an
        /// error and without getting slower. On Haiku 5.5 the flag is worth as much: a warm process
        /// took a median 0.62 s to the first word of a plain answer with it and 2.6 s without
        /// (eight runs each, CLI 2.1.332). Nothing else tried helped, all measured the same way:
        /// `CLAUDE_CODE_DISABLE_THINKING` and `CLAUDE_CODE_DISABLE_ADAPTIVE_THINKING` leave the
        /// thinking blocks in place (a "What do I say" still thought for 300 to 700 tokens, so its
        /// first word came after 1.2 to 3.3 s), and neither `--setting-sources`, `--restricted`,
        /// `--prompt-suggestions false`, `--system-prompt-snapshot off`, dropping
        /// `--replay-user-messages`, the telemetry and updater switches nor fewer tools moved the
        /// median outside the run-to-run spread. Nor did the CLI's hidden `--thinking disabled`
        /// (it takes enabled, adaptive or disabled): on Haiku 5.5, three runs each in alternating
        /// order, a plain question had a median first word of 0.55 s against 0.66 s, with one run
        /// at 2.82 s and 685 output tokens, and an Answer 3.66 s against 3.41 s with 650 to 850
        /// output tokens against 420 to 790. The model still thought, so the flag is not passed.
        public static let liveEffort = "low"

        /// `--effort` for the summary. At the CLI's default effort a 4.5-minute Portuguese meeting
        /// on Sonnet 5.5 took 45 s to the first word and 9,596 output tokens for a summary of about
        /// 2,400 tokens, the rest being hidden thinking, at about $0.14. The same request replayed
        /// at medium took 28 s and 3,529 tokens, and at low 19 s and 2,457 tokens; both kept the six
        /// sections, the action items and the timecodes (CLI 2.1.332, one meeting). The summary is
        /// about 80% of what a meeting spends and the longest wait in the product. Medium rather
        /// than low because one meeting is a thin basis, and it leaves more reasoning for longer or
        /// denser ones.
        public static let summaryEffort = "medium"

        /// What `--effort` is given for this profile.
        public var effort: String {
            switch self {
            case .live: Self.liveEffort
            case .summary: Self.summaryEffort
            }
        }
    }

    public enum Start: Sendable, Equatable {
        /// The first spawn of a session. `--session-id` makes the CLI use our identifier.
        case new(sessionID: String, name: String)
        /// Every later spawn. The CLI rejects `--session-id` and `--resume` together.
        case resume(sessionID: String)
    }

    /// The only tools the app ever lets this process use. Nothing that writes, edits or runs commands.
    public static let allowedTools = ["Read", "Grep", "Glob", "WebSearch"]
    public static let maximumNameLength = 80
    static let fallbackName = "TaskBar meeting"

    /// The model alias or name for `--model`. Nil leaves the flag out, so Claude Code uses the
    /// model the user configured there.
    public var model: String?
    public var systemPrompt: String
    public var tools: [String]
    public var profile: Profile
    public var start: Start

    public init(model: String?, systemPrompt: String, tools: [String], profile: Profile, start: Start) {
        self.model = model
        self.systemPrompt = systemPrompt
        self.tools = Self.sanitizedTools(tools)
        self.profile = profile
        self.start = start
    }

    public var arguments: [String] {
        var arguments = [
            "--print",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--include-partial-messages",
            "--replay-user-messages"
        ]
        if let model { arguments += ["--model", model] }
        arguments += ["--effort", profile.effort]
        arguments += [
            "--system-prompt", systemPrompt,
            "--tools", tools.joined(separator: ","),
            "--permission-mode", "dontAsk"
        ]
        switch start {
        case .new(let sessionID, let name):
            arguments += ["--session-id", sessionID, "-n", Self.sanitizedName(name)]
        case .resume(let sessionID):
            arguments += ["--resume", sessionID]
        }
        arguments += [
            "--disable-slash-commands",
            "--strict-mcp-config",
            "--settings", settings
        ]
        return arguments
    }

    /// Variables to add to the inherited environment. Memory files are switched off so a stray
    /// CLAUDE.md in the user's home cannot reach the meeting, and the thinking budget is set to
    /// zero, which is the environment form of the `alwaysThinkingEnabled` setting (the 5.5 models
    /// ignore both, see `Profile`).
    public var environment: [String: String] {
        ["CLAUDE_CODE_DISABLE_CLAUDE_MDS": "1", "MAX_THINKING_TOKENS": "0"]
    }

    /// The `--settings` value. Hooks are always off, with the key `ClaudeCLI` uses, and thinking is
    /// asked to be off, which the 5.5 models ignore (see `Profile`).
    public var settings: String {
        #"{"disableAllHooks":true,"alwaysThinkingEnabled":false}"#
    }

    // MARK: Helpers

    /// Keeps the allowed tools, once each and in the order given. Anything else (Bash, Edit,
    /// Write, an MCP tool) is dropped, so it can never reach the command line.
    public static func sanitizedTools(_ tools: [String]) -> [String] {
        var seen = Set<String>()
        return tools.filter { allowedTools.contains($0) && seen.insert($0).inserted }
    }

    /// The `-n` display name: one line, trimmed and at most 80 characters.
    public static func sanitizedName(_ name: String) -> String {
        let singleLine = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let shortened = String(singleLine.prefix(maximumNameLength)).trimmingCharacters(in: .whitespaces)
        return shortened.isEmpty ? fallbackName : shortened
    }

    /// `.resume` when the session already has a conversation on disk, otherwise `.new`.
    ///
    /// A process that was started and stopped without a single turn leaves no file, and resuming
    /// such a session fails, so the file decides rather than the fact that we spawned before.
    public static func startMode(
        sessionID: String,
        name: String,
        cwd: String,
        projectsDirectory: URL
    ) -> Start {
        let locator = TranscriptLocator(projectsDirectory: projectsDirectory)
        if let file = locator.transcriptURL(sessionID: sessionID, cwd: cwd),
           let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int,
           size > 0 {
            return .resume(sessionID: sessionID)
        }
        return .new(sessionID: sessionID, name: name)
    }
}
