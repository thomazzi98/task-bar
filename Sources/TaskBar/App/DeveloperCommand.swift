import Foundation
import TaskBarCore

/// Headless commands for checking the app's building blocks from a terminal, without the UI.
///
/// They run the same code paths as the app, which makes them handy for bug reports and for
/// verifying a build:
///
///     TaskBar.app/Contents/MacOS/TaskBar --agents
///
/// This type parses the arguments and dispatches; `DeveloperReports` does the work and prints.
@MainActor
enum DeveloperCommand {
    case help
    case agents
    case system
    case calendar
    case printHookScript
    case printHookSettings
    case installHooks
    case uninstallHooks
    case polish(style: PolishStyle, preference: PolisherPreference)
    case transcribe(file: URL, locale: Locale)
    case renderSnapshots(directory: URL)
    case renderLive(directory: URL)
    case ports
    case drives
    case devices
    case tokenUsage(period: UsagePeriod)
    case git(path: String)
    case ask(question: String)
    case meetingAsk(MeetingAskOptions)
    case meetingSummarize(MeetingSummarizeOptions)
    /// The command was recognised but its arguments are unusable. Reported, instead of starting the app.
    case usageError(String)

    static let usage = """
    TaskBar — menu bar productivity app. Run without arguments to start the app.

    Self-test commands:
      --agents                         List the Claude Code sessions TaskBar can see.
      --system                         Print one reading of CPU, memory, processes and Docker.
      --calendar                       Show calendar access and the next week's events.
      --install-hooks                  Install the Claude Code hooks (same as the Settings button).
      --uninstall-hooks                Remove the Claude Code hooks.
      --print-hook-script              Print the hook relay script.
      --print-hook-settings            Print the settings.json fragment that registers the hooks.
      --polish <note|prompt>           Rewrite text from standard input with "Tidy up".
          [--engine auto|apple|claude]
      --transcribe <audio-file>        Transcribe an audio file with the dictation engine.
          [--locale <bcp47>]
      --render-snapshots <directory>   Render every screen with sample data to PNG files.
      --render-live <directory>        Render the live-data screens from this Mac to PNG files.
                                       Run through `open -W -n TaskBar.app --args ...` so macOS
                                       asks for Bluetooth on behalf of the app, not the terminal.
      --ports                          List the TCP ports that are listening, with their owners.
      --drives                         List the mounted volumes with their space and flags.
      --devices                        List connected peripherals and their battery levels.
      --usage [today|7d|30d|all]      Summarise Claude Code token usage (default 7d).
      --git <path>                     Summarise the Git repository at that path.
      --ask "<question>"               Ask the Mac assistant once: print the snapshot it would get,
                                       then its answer and proposed actions. Never runs an action.
      --meeting-ask <folder>           Ask the meeting assistant once, working in <folder>, and print
          --question "<text>"          the answer as it streams. Timings, token use and the command
          [--action answer|say|recap|explain|actions|email]   that continues the conversation in
          [--transcript <file>]        Claude Code go to standard error. --transcript is sent as the
          [--screenshot <image>]       new part of the transcript. --dry-run prints the command line
          [--session <uuid>]           and the message instead of running them.
          [--model <alias>] [--language pt-BR|en-US] [--dry-run]
      --meeting-summarize <file>       Summarise a transcript file in a fresh session that works in
          [--language pt-BR|en-US]     the file's folder. The Markdown goes to standard output.
          [--model <alias>]
      --help                           Show this message.
    """

    init?(arguments: [String]) {
        let options = Array(arguments.dropFirst())
        guard let name = options.first(where: { $0.hasPrefix("--") }) else { return nil }

        func value(after flag: String) -> String? {
            guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1) else { return nil }
            return options[index + 1]
        }

        switch name {
        case "--help":
            self = .help
        case "--agents":
            self = .agents
        case "--system":
            self = .system
        case "--calendar":
            self = .calendar
        case "--print-hook-script":
            self = .printHookScript
        case "--print-hook-settings":
            self = .printHookSettings
        case "--install-hooks":
            self = .installHooks
        case "--uninstall-hooks":
            self = .uninstallHooks
        case "--polish":
            let style = PolishStyle(rawValue: value(after: "--polish") ?? "") ?? .note
            let preference: PolisherPreference = switch value(after: "--engine") {
            case "apple": .appleIntelligence
            case "claude": .claude
            default: .automatic
            }
            self = .polish(style: style, preference: preference)
        case "--transcribe":
            guard let path = value(after: "--transcribe") else { return nil }
            let locale = value(after: "--locale").map(Locale.init(identifier:)) ?? .current
            self = .transcribe(file: URL(fileURLWithPath: path), locale: locale)
        case "--render-live":
            guard let path = value(after: "--render-live") else { return nil }
            self = .renderLive(directory: URL(fileURLWithPath: path, isDirectory: true))
        case "--render-snapshots":
            guard let path = value(after: "--render-snapshots") else { return nil }
            self = .renderSnapshots(directory: URL(fileURLWithPath: path, isDirectory: true))
        case "--ports":
            self = .ports
        case "--drives":
            self = .drives
        case "--devices":
            self = .devices
        case "--usage":
            let period: UsagePeriod = switch value(after: "--usage") {
            case "today": .today
            case "30d": .month
            case "all": .all
            default: .week
            }
            self = .tokenUsage(period: period)
        case "--git":
            guard let path = value(after: "--git") else { return nil }
            self = .git(path: path)
        case "--ask":
            guard let question = value(after: "--ask"), !question.isEmpty else { return nil }
            self = .ask(question: question)
        case "--meeting-ask":
            self = Self.parseMeetingAsk(options: options, value: value(after:))
        case "--meeting-summarize":
            self = Self.parseMeetingSummarize(value: value(after:))
        default:
            // Unknown flags (macOS passes some of its own) start the app normally.
            return nil
        }
    }

    /// Runs the command and returns the process exit code.
    func run() async -> Int32 {
        do {
            switch self {
            case .help: print(Self.usage)
            case .agents: try await DeveloperReports.agents()
            case .system: await DeveloperReports.system()
            case .calendar: DeveloperReports.calendar()
            case .printHookScript: DeveloperReports.hookScript()
            case .printHookSettings: try DeveloperReports.hookSettings()
            case .installHooks: try DeveloperReports.installHooks()
            case .uninstallHooks: try DeveloperReports.uninstallHooks()
            case .polish(let style, let preference): try await DeveloperReports.polish(style: style, preference: preference)
            case .transcribe(let file, let locale): try await DeveloperReports.transcribe(file: file, locale: locale)
            case .renderSnapshots(let directory): try DeveloperReports.renderSnapshots(directory: directory)
            case .renderLive(let directory): try await DeveloperReports.renderLive(directory: directory)
            case .ports: await DeveloperReports.ports()
            case .drives: DeveloperReports.drives()
            case .devices: DeveloperReports.devices()
            case .tokenUsage(let period): await DeveloperReports.usage(period: period)
            case .git(let path): try await DeveloperReports.git(path: path)
            case .ask(let question): try await DeveloperReports.ask(question: question)
            case .meetingAsk(let options): try await DeveloperReports.meetingAsk(options)
            case .meetingSummarize(let options): try await DeveloperReports.meetingSummarize(options)
            case .usageError(let message): throw DeveloperUsageError(message: message)
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}

/// What `--meeting-ask` was given.
struct MeetingAskOptions: Sendable {
    var folder: URL
    var action: MeetingAction
    var transcriptFile: URL?
    var screenshotFile: URL?
    var sessionID: String?
    var model: String
    var languageCode: String
    var dryRun: Bool
}

/// What `--meeting-summarize` was given.
struct MeetingSummarizeOptions: Sendable {
    var transcriptFile: URL
    var model: String
    var languageCode: String
}

struct DeveloperUsageError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension DeveloperCommand {
    /// The meeting commands report bad arguments instead of falling through to the app, so a typo
    /// does not open the menu bar app in the middle of a terminal session.
    static func parseMeetingAsk(options: [String], value: (String) -> String?) -> DeveloperCommand {
        guard let folder = value("--meeting-ask"), !folder.hasPrefix("--") else {
            return .usageError("--meeting-ask needs the meeting folder, then --question \"<text>\" or --action.")
        }
        let question = value("--question")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let screenshot = value("--screenshot")

        let action: MeetingAction
        switch value("--action") {
        case nil:
            if screenshot != nil {
                action = .screenshot(question: question)
            } else if let question, !question.isEmpty {
                action = .question(question)
            } else {
                return .usageError("--meeting-ask needs --question \"<text>\" or --action.")
            }
        case "answer": action = .answerLastQuestion
        case "say": action = .whatToSayNow
        case "recap": action = .recap(minutes: nil)
        case "explain": action = .explain
        case "actions": action = .actionItemsSoFar
        case "email": action = .followUpEmail
        case .some(let other):
            return .usageError("unknown --action \"\(other)\" (use answer, say, recap, explain, actions or email).")
        }

        return .meetingAsk(MeetingAskOptions(
            folder: URL(fileURLWithPath: folder, isDirectory: true),
            action: action,
            transcriptFile: value("--transcript").map { URL(fileURLWithPath: $0) },
            screenshotFile: screenshot.map { URL(fileURLWithPath: $0) },
            sessionID: value("--session"),
            model: value("--model") ?? "sonnet",
            languageCode: value("--language") ?? "en-US",
            dryRun: options.contains("--dry-run")
        ))
    }

    static func parseMeetingSummarize(value: (String) -> String?) -> DeveloperCommand {
        guard let file = value("--meeting-summarize"), !file.hasPrefix("--") else {
            return .usageError("--meeting-summarize needs a transcript file.")
        }
        return .meetingSummarize(MeetingSummarizeOptions(
            transcriptFile: URL(fileURLWithPath: file),
            model: value("--model") ?? "sonnet",
            languageCode: value("--language") ?? "en-US"
        ))
    }
}
