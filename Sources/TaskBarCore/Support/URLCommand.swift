import Foundation

/// An action requested through the `taskbar://` URL scheme, for automation tools such as
/// Shortcuts, Raycast or a shell script:
///
///     open "taskbar://new-task?title=Call%20the%20bank"
///     open "taskbar://task/6F2C0F0E-5B7A-4C1D-9E3A-2D8B7A1C4E90"
///
/// Commands can only show the app or add content. Nothing destructive is reachable by URL,
/// since any app or web page is able to open one.
public enum URLCommand: Equatable, Sendable {
    case open
    case toggle
    case close
    /// Shows the tab with the given name (`tasks`, `notes`, `links`, `clipboard`, `agents`, `meetings`,
    /// `git`, `calendar`, `system`). `ask` opens System on its Ask segment. The name is not validated
    /// here: the app ignores one it does not know.
    case showTab(String)
    case addTask(title: String)
    /// Shows the popover on that task, as clicking its reminder does. It only shows: a task that
    /// does not exist is ignored by the app.
    case showTask(UUID)
    case addNote(text: String, isPrompt: Bool)
    /// Shows the meeting panel's Ready card. A URL can never start a recording: any app or web
    /// page can open one, and capturing audio has to be the user's own act.
    case showMeetingPanel
    /// Shows the screen recorder's picker, where the person chooses what to record. It never starts
    /// a recording by itself, which is what makes it safe to offer: nothing is captured until the
    /// person has chosen on screen.
    case recordScreen

    /// A short name for logs that carries none of the user's text.
    public var name: String {
        switch self {
        case .open: "open"
        case .toggle: "toggle"
        case .close: "close"
        case .showTab: "tab"
        case .addTask: "new-task"
        case .showTask: "task"
        case .addNote(_, let isPrompt): isPrompt ? "new-prompt" : "new-note"
        case .showMeetingPanel: "meeting"
        case .recordScreen: "record-screen"
        }
    }

    /// Whether the command must be ignored while a meeting is in `phase`. Any app or web page can
    /// open a `taskbar://` link, and `record-screen` puts an overlay over every display: it must not
    /// be possible to raise one over a call that is being prepared or recorded. The person has the
    /// shortcut, the menu and the controls for that.
    public func isIgnored(whileMeeting phase: MeetingPhase) -> Bool {
        if case .recordScreen = self { return !phase.canStart }
        return false
    }

    public static let scheme = "taskbar"
    /// Longest text accepted from a URL, to keep a malformed link from flooding the data file.
    static let maximumTextLength = 20_000

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }

        // `taskbar://tab/notes` has the action in the host and the argument in the path.
        let action = (components.host ?? "").lowercased()
        let argument = components.path.split(separator: "/").first.map { String($0).lowercased() }
        func query(_ name: String) -> String? {
            let value = components.queryItems?.first { $0.name == name }?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let value, !value.isEmpty else { return nil }
            return String(value.prefix(Self.maximumTextLength))
        }

        switch action {
        case "open", "show":
            self = .open
        case "toggle":
            self = .toggle
        case "close", "hide":
            self = .close
        case "tab":
            guard let argument else { return nil }
            self = .showTab(argument)
        case "meeting":
            self = .showMeetingPanel
        case "record-screen":
            self = .recordScreen
        case "task":
            // The path is `/<id>`; it was lowercased above, which a UUID reads in any case.
            guard let argument, let id = UUID(uuidString: argument) else { return nil }
            self = .showTask(id)
        case "new-task":
            guard let title = query("title") else { return nil }
            self = .addTask(title: title)
        case "new-note", "new-prompt":
            guard let text = query("text") else { return nil }
            self = .addNote(text: text, isPrompt: action == "new-prompt" || query("kind") == "prompt")
        default:
            return nil
        }
    }
}
