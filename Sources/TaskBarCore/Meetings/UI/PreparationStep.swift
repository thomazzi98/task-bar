import Foundation

/// What a recording that is getting ready is waiting for, in the words the card shows. "Getting
/// ready…" for possibly minutes (a speech model downloading, a permission prompt unanswered) says
/// nothing; this names the step.
public enum PreparationStep: Equatable, Sendable {
    case microphone
    /// The speech model of `language` is being downloaded, `fraction` of it done when the system says.
    case speechModel(language: String, fraction: Double?)
    case starting

    /// - Parameters:
    ///   - isAskingForMicrophone: The system's microphone prompt is up, or about to be.
    ///   - speechModel: What is known about the model of the meeting's language.
    public static func current(
        isAskingForMicrophone: Bool,
        speechModel: SpeechModelState,
        language: MeetingLanguage
    ) -> PreparationStep {
        if isAskingForMicrophone { return .microphone }
        if case .downloading(let fraction) = speechModel {
            return .speechModel(language: language.englishName, fraction: fraction)
        }
        return .starting
    }

    public var text: String {
        switch self {
        case .microphone:
            "Asking for the microphone…"
        case .speechModel(let language, let fraction):
            "Downloading the \(language) speech model…" + (fraction.map { " \(Int(($0 * 100).rounded()))%" } ?? "")
        case .starting:
            "Starting…"
        }
    }
}

/// The title a meeting about to start gets, and the calendar event it keeps.
///
/// Any way of starting (the panel's Ready card, the Meetings tab, a shortcut) goes through this, so
/// none of them names a meeting by a timestamp that was made up an hour ago.
public enum DraftTitle {
    /// What the default title begins with.
    public static let placeholderPrefix = "Meeting · "

    public struct Resolution: Equatable, Sendable {
        public var title: String
        public var event: MeetingCalendarEvent?
    }

    /// - Parameters:
    ///   - title: What the draft says now: typed by the person, or filled in by an earlier call.
    ///   - event: The calendar event the draft already carries.
    ///   - continuesAMeeting: The draft carries on from an earlier meeting, whose title was made from that one's.
    ///   - inProgress: The calendar event on right now, if there is one.
    ///   - defaultTitle: The title for a meeting nobody named, made from the current time.
    public static func resolve(
        title: String,
        event: MeetingCalendarEvent?,
        continuesAMeeting: Bool,
        inProgress: MeetingCalendarEvent?,
        now: Date,
        defaultTitle: String
    ) -> Resolution {
        if continuesAMeeting, !title.isEmpty { return Resolution(title: title, event: event) }

        var current = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var carried = event
        // A title the app made up, or the name of an event that is over, was never the person's. An
        // event is over from its end on, as the calendar's Record pill counts it (`offersRecording`).
        if current.hasPrefix(placeholderPrefix) || (carried.map { $0.title == current && $0.end <= now } ?? false) {
            current = ""
            carried = nil
        }
        guard current.isEmpty else { return Resolution(title: title, event: carried) }
        if let inProgress { return Resolution(title: inProgress.title, event: inProgress) }
        return Resolution(title: defaultTitle, event: nil)
    }
}

/// Whether the Claude Code CLI is signed in, asked of the CLI itself with its own status command:
/// quick, and without reading any keychain or credential file here. Only the yes or no is read from
/// what it prints.
public enum ClaudeSignInProbe {
    public static func check(executable: URL, timeout: TimeInterval = 4) async -> ClaudeSignIn {
        guard let output = try? await ProcessRunner.run(
            executable: executable, arguments: ["auth", "status", "--json"], timeout: timeout
        ), !output.timedOut else { return .unknown }
        return interpret(output.standardOutput)
    }

    /// `{"loggedIn": true, ...}`. Anything else says nothing about it.
    static func interpret(_ output: Data) -> ClaudeSignIn {
        guard let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
              let loggedIn = object["loggedIn"] as? Bool
        else { return .unknown }
        return loggedIn ? .signedIn : .signedOut
    }
}
