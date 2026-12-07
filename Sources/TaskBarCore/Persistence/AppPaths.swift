import Foundation

/// Every file-system location the app touches, in one place. Tests build an instance rooted
/// in a temporary directory; the app uses `AppPaths.live()`.
public struct AppPaths: Sendable, Equatable {
    /// `~/Library/Application Support/TaskBar`
    public let supportDirectory: URL
    /// `~/.claude`
    public let claudeDirectory: URL
    /// Where each recorded meeting gets its own folder: `~/TaskBar Meetings`. It lives outside
    /// Application Support on purpose, because the user is meant to open these folders in Claude
    /// Code and in Finder.
    public let meetingsDirectory: URL
    /// Where screen recordings made on their own are saved: `~/Movies/TaskBar Recordings`. One made
    /// during a meeting is saved in that meeting's folder instead.
    public let recordingsDirectory: URL

    /// `meetingsDirectory` and `recordingsDirectory` default to folders inside `supportDirectory`,
    /// so every caller that builds paths by hand (tests, snapshot rendering) stays inside its
    /// scratch folder.
    public init(
        supportDirectory: URL,
        claudeDirectory: URL,
        meetingsDirectory: URL? = nil,
        recordingsDirectory: URL? = nil
    ) {
        self.supportDirectory = supportDirectory
        self.claudeDirectory = claudeDirectory
        self.meetingsDirectory = meetingsDirectory
            ?? supportDirectory.appendingPathComponent("Meetings", isDirectory: true)
        self.recordingsDirectory = recordingsDirectory
            ?? supportDirectory.appendingPathComponent("Recordings", isDirectory: true)
    }

    /// Environment variable that relocates TaskBar's own data, e.g. to try a build against
    /// a scratch folder. The hook script honours the same variable.
    public static let dataDirectoryVariable = "TASKBAR_DATA_DIR"
    /// Environment variable that points at Claude Code's data, overriding its own
    /// `CLAUDE_CONFIG_DIR` and the default `~/.claude`.
    public static let claudeDirectoryVariable = "TASKBAR_CLAUDE_DIR"
    /// Environment variable that relocates the meetings folder on its own. Without it, a custom
    /// `TASKBAR_DATA_DIR` still keeps meetings inside that scratch folder.
    public static let meetingsDirectoryVariable = "TASKBAR_MEETINGS_DIR"
    /// The same for the folder of screen recordings made on their own.
    public static let recordingsDirectoryVariable = "TASKBAR_RECORDINGS_DIR"

    public static func live(environment: [String: String] = ProcessInfo.processInfo.environment) -> AppPaths {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        func directory(_ variable: String) -> URL? {
            guard let path = environment[variable], !path.isEmpty else { return nil }
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }

        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? home.appendingPathComponent("Library/Application Support")
        let dataDirectory = directory(dataDirectoryVariable)
        return AppPaths(
            supportDirectory: dataDirectory
                ?? applicationSupport.appendingPathComponent("TaskBar", isDirectory: true),
            claudeDirectory: directory(claudeDirectoryVariable)
                ?? directory("CLAUDE_CONFIG_DIR")
                ?? home.appendingPathComponent(".claude", isDirectory: true),
            meetingsDirectory: directory(meetingsDirectoryVariable)
                ?? dataDirectory?.appendingPathComponent("Meetings", isDirectory: true)
                ?? home.appendingPathComponent("TaskBar Meetings", isDirectory: true),
            recordingsDirectory: directory(recordingsDirectoryVariable)
                ?? dataDirectory?.appendingPathComponent("Recordings", isDirectory: true)
                ?? home.appendingPathComponent("Movies/TaskBar Recordings", isDirectory: true)
        )
    }

    // MARK: TaskBar data

    public var tasksFile: URL { supportDirectory.appendingPathComponent("tasks.json") }
    public var notesFile: URL { supportDirectory.appendingPathComponent("notes.json") }
    public var clipboardFile: URL { supportDirectory.appendingPathComponent("clipboard.json") }
    public var linksFile: URL { supportDirectory.appendingPathComponent("links.json") }
    /// Repositories the user added by hand in the Git tab.
    public var gitReposFile: URL { supportDirectory.appendingPathComponent("git-repos.json") }
    /// The user's saved meeting presets (instructions, answer style and glossary per kind of meeting).
    public var meetingPresetsFile: URL { supportDirectory.appendingPathComponent("meeting-presets.json") }

    /// Where the speech model for Whisper is kept when TaskBar downloads it, on the person's say-so.
    public var modelsDirectory: URL {
        supportDirectory.appendingPathComponent("Models", isDirectory: true)
    }

    /// Spool directory the Claude Code hook script drops event files into.
    public var hookEventsDirectory: URL {
        supportDirectory.appendingPathComponent("hook-events", isDirectory: true)
    }

    /// Holds the app's process ID while it runs, so the hook script can no-op otherwise.
    public var hookPIDFile: URL { hookEventsDirectory.appendingPathComponent(".pid") }

    public var hookScript: URL {
        supportDirectory.appendingPathComponent("hooks/taskbar-hook.sh")
    }

    // MARK: Claude Code data (read-only, except settings when the user installs hooks)

    public var claudeSessionsDirectory: URL {
        claudeDirectory.appendingPathComponent("sessions", isDirectory: true)
    }

    public var claudeProjectsDirectory: URL {
        claudeDirectory.appendingPathComponent("projects", isDirectory: true)
    }

    public var claudeIDEDirectory: URL {
        claudeDirectory.appendingPathComponent("ide", isDirectory: true)
    }

    public var claudeSettingsFile: URL { claudeDirectory.appendingPathComponent("settings.json") }
}
