import Foundation

/// Whether the app may use the microphone, reduced to what the preflight card says about it.
public enum MicrophoneAccess: Equatable, Sendable {
    case allowed
    /// The system has not asked yet; asking shows its prompt.
    case notAsked
    case denied
    /// A profile or parental control forbids it, so there is nothing to switch on.
    case restricted
}

/// Whether the on-device speech model for the meeting's language is on this Mac.
public enum SpeechModelState: Equatable, Sendable {
    /// Not looked at yet. The card says nothing about it until it is known.
    case unknown
    case unsupported
    case notInstalled
    /// The fraction done, 0...1, when the system reports one.
    case downloading(Double?)
    case installed
    case failed(String)
}

/// What is known about capturing the Mac's audio. There is no way to ask the system whether the
/// permission was given, so it is only ever known by trying.
public enum MacAudioState: Equatable, Sendable {
    case untested
    /// A sound check is running. `isListening` is false while capture is still starting, which
    /// can wait for the user to answer the system's permission prompt.
    case checking(isListening: Bool)
    /// A sound check heard the Mac's audio, or a meeting did, at this time.
    case heard(Date)
    case blocked(SoundCheckVerdict)
}

/// Whether the app may capture the screen, for the Screen key. It is only ever asked for when the
/// person presses Allow: asking in the middle of a call would put the system's prompt over it.
public enum ScreenAccess: Equatable, Sendable {
    case allowed
    /// Not allowed. The system does not say whether it was ever asked.
    case notAllowed
    /// Allow was pressed in this run. Turning the switch on in System Settings needs TaskBar
    /// reopened before it counts, which is not something to do during a recording.
    case requested
}

/// Whether the Claude Code CLI is signed in, from its own status command.
public enum ClaudeSignIn: Equatable, Sendable {
    /// Not looked at yet, or the answer could not be read.
    case unknown
    case signedIn
    case signedOut
}

/// What a button on the preflight card does.
public enum PreflightAction: String, Equatable, Sendable, CaseIterable {
    case allowMicrophone
    case openMicrophoneSettings
    case soundCheck
    case openSystemAudioSettings
    case downloadSpeechModel
    case allowScreen
    case openScreenSettings
    case copySignInCommand

    public var title: String {
        switch self {
        case .allowMicrophone, .allowScreen: "Allow"
        case .openMicrophoneSettings, .openSystemAudioSettings, .openScreenSettings: "Open Privacy Settings"
        case .soundCheck: "Sound check"
        case .downloadSpeechModel: "Download"
        case .copySignInCommand: "Copy command"
        }
    }

    /// What pressing it does, for its tooltip: a name like "Sound check" says what it is called, not
    /// what happens.
    public var help: String {
        switch self {
        case .allowMicrophone: "Ask macOS for access to the microphone"
        case .allowScreen: "Ask macOS for Screen Recording now, so the Screen key never asks during a call"
        case .openMicrophoneSettings, .openSystemAudioSettings, .openScreenSettings:
            "Open Privacy & Security in System Settings"
        case .soundCheck: "Plays a short sound and checks TaskBar hears it"
        case .downloadSpeechModel: "Download the speech model for this language"
        case .copySignInCommand: "Copy the command that signs Claude Code in"
        }
    }
}

/// One row of the preflight card.
public struct PreflightItem: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case microphone
        case macAudio
        case screen
        case speechModel
        case claudeCode
    }

    public enum State: Equatable, Sendable {
        case ok
        /// Only the microphone: a recording cannot start without it, and so it is the only row drawn in amber.
        case needsAction
        case working
        /// Grey information: something the meeting will ask for when it needs it, or do without.
        case notice
    }

    public var kind: Kind
    public var state: State
    public var title: String
    public var detail: String
    /// A second, quieter line: what to try.
    public var hint: String?
    public var actions: [PreflightAction]

    public var id: String { kind.rawValue }

    /// A recording cannot start without the microphone. Everything else degrades.
    public var isRequired: Bool { kind == .microphone }

    /// With one button it stands beside the text; with more they go on a line of their own under
    /// it, because two do not leave the text room to read.
    public var buttonsWrap: Bool { actions.count > 1 }

    public init(
        kind: Kind,
        state: State,
        title: String,
        detail: String,
        hint: String? = nil,
        actions: [PreflightAction] = []
    ) {
        self.kind = kind
        self.state = state
        self.title = title
        self.detail = detail
        self.hint = hint
        self.actions = actions
    }
}

/// What the preflight card is worked out from.
public struct PreflightInputs: Equatable, Sendable {
    public var microphone: MicrophoneAccess
    public var macAudio: MacAudioState
    public var speechModel: SpeechModelState
    public var language: MeetingLanguage
    /// Where Claude Code was found, as the card should show it; nil when it was not found.
    public var claudePath: String?
    public var screen: ScreenAccess
    public var claudeSignIn: ClaudeSignIn

    public init(
        microphone: MicrophoneAccess,
        macAudio: MacAudioState,
        speechModel: SpeechModelState,
        language: MeetingLanguage,
        claudePath: String?,
        screen: ScreenAccess = .allowed,
        claudeSignIn: ClaudeSignIn = .unknown
    ) {
        self.microphone = microphone
        self.macAudio = macAudio
        self.speechModel = speechModel
        self.language = language
        self.claudePath = claudePath
        self.screen = screen
        self.claudeSignIn = claudeSignIn
    }
}

/// The rules of the preflight card: which rows there are, what each says, and when the card is
/// worth showing at all.
public enum MeetingPreflight {
    public static let speakersHint = "Using speakers: your microphone also hears the others. Headphones give a cleaner transcript."

    /// The rows for the current state, in the order they are shown. The speech model row is left
    /// out until its state is known.
    public static func items(for inputs: PreflightInputs, timeZone: TimeZone = .current) -> [PreflightItem] {
        var items = [
            microphoneItem(inputs.microphone),
            macAudioItem(inputs.macAudio, timeZone: timeZone),
            screenItem(inputs.screen)
        ]
        if let model = speechModelItem(inputs.speechModel, language: inputs.language) { items.append(model) }
        items.append(claudeItem(path: inputs.claudePath, signIn: inputs.claudeSignIn))
        return items
    }

    /// The card is shown while the microphone needs attention, something is being worked on, or a
    /// grey row has a button worth pressing before the first call: a Mac audio that was never
    /// tried, a speech model not yet on this Mac, Claude Code not signed in. With everything in
    /// order it stays out of the way. The Screen row is optional and never brings the card by
    /// itself; it shows when the card does.
    public static func isNeeded(_ items: [PreflightItem]) -> Bool {
        items.contains { item in
            switch item.state {
            case .needsAction, .working: true
            case .notice: item.kind != .screen && !item.actions.isEmpty
            case .ok: false
            }
        }
    }

    /// The height the rows need, in points, for a card of fixed size. Estimated from how many
    /// lines each row's text takes, rounded up, because a row cut off is worse than spare room.
    public static func height(of items: [PreflightItem]) -> Double {
        guard !items.isEmpty else { return 0 }
        return headerHeight + items.reduce(0) { $0 + height(of: $1) + rowSpacing } - rowSpacing
    }

    /// One row: its first line, every line the text takes past it, the quiet line under it, and
    /// the buttons' own line when they do not fit beside the text.
    public static func height(of item: PreflightItem) -> Double {
        let hasHint = item.hint != nil
        return rowHeight
            + Double(max(lineCount(of: item) - 1, 0)) * lineHeight
            + Double(hintLineCount(of: item)) * hintLineHeight + (hasHint ? 1 : 0)
            + (item.buttonsWrap ? buttonLineHeight + rowSpacing : 0)
    }

    /// The heading and the gap that separates the section from the rest of the card.
    public static let headerHeight = 30.0
    /// A row's first line, with the room around it that centres it on a button.
    public static let rowHeight = 24.0
    public static let rowSpacing = 2.0
    static let lineHeight = 14.0
    static let hintLineHeight = 13.0
    static let buttonLineHeight = 24.0
    /// Characters of the row's type that fit on a line, with room to spare: less when a button
    /// stands beside the text.
    static let charactersPerLineBesideButton = 40
    static let charactersPerLineFullWidth = 54

    /// Lines the title and the detail take together: they run on as one paragraph.
    static func lineCount(of item: PreflightItem) -> Int {
        max(lines(in: "\(item.title)  \(item.detail)", per: charactersPerLine(of: item)), 1)
    }

    static func hintLineCount(of item: PreflightItem) -> Int {
        item.hint.map { lines(in: $0, per: charactersPerLine(of: item)) } ?? 0
    }

    private static func charactersPerLine(of item: PreflightItem) -> Int {
        item.actions.count == 1 ? charactersPerLineBesideButton : charactersPerLineFullWidth
    }

    private static func lines(in text: String, per width: Int) -> Int {
        (text.count + width - 1) / width
    }

    // MARK: Rows

    private static func microphoneItem(_ access: MicrophoneAccess) -> PreflightItem {
        let title = "Microphone"
        switch access {
        case .allowed:
            return PreflightItem(kind: .microphone, state: .ok, title: title, detail: "Allowed")
        case .notAsked:
            return PreflightItem(
                kind: .microphone, state: .needsAction, title: title,
                detail: "Needed to hear you", actions: [.allowMicrophone]
            )
        case .denied:
            return PreflightItem(
                kind: .microphone, state: .needsAction, title: title,
                detail: "Access is off.", actions: [.openMicrophoneSettings]
            )
        case .restricted:
            return PreflightItem(
                kind: .microphone, state: .needsAction, title: title,
                detail: "Restricted on this Mac."
            )
        }
    }

    private static func macAudioItem(_ state: MacAudioState, timeZone: TimeZone) -> PreflightItem {
        let title = "This Mac's audio"
        switch state {
        case .untested:
            return PreflightItem(
                kind: .macAudio, state: .notice, title: title,
                detail: "Will ask when you start. It carries the other side.", actions: [.soundCheck]
            )
        case .checking(let isListening):
            return PreflightItem(
                kind: .macAudio, state: .working, title: title,
                detail: isListening ? "Listening for a short sound…" : "Starting… macOS may ask for permission."
            )
        case .heard(let date):
            return PreflightItem(
                kind: .macAudio, state: .ok, title: title,
                detail: "Heard on \(MeetingTextTools.format(date, "d MMM", in: timeZone))", actions: [.soundCheck]
            )
        case .blocked(let verdict):
            return PreflightItem(
                kind: .macAudio, state: .notice, title: title,
                detail: verdict.title, hint: verdict.advice,
                actions: verdict.suggestsPrivacySettings ? [.openSystemAudioSettings, .soundCheck] : [.soundCheck]
            )
        }
    }

    private static func speechModelItem(_ state: SpeechModelState, language: MeetingLanguage) -> PreflightItem? {
        let title = "Speech model"
        switch state {
        case .unknown:
            return nil
        case .installed:
            return PreflightItem(kind: .speechModel, state: .ok, title: title, detail: "\(language.displayName) is ready")
        case .notInstalled:
            return PreflightItem(
                kind: .speechModel, state: .notice, title: title,
                detail: "\(language.displayName) is not downloaded yet", actions: [.downloadSpeechModel]
            )
        case .downloading(let fraction):
            let percent = fraction.map { " \(Int(($0 * 100).rounded()))%" } ?? ""
            return PreflightItem(
                kind: .speechModel, state: .working, title: title,
                detail: "Downloading the \(language.englishName) speech model…\(percent)"
            )
        case .unsupported:
            return PreflightItem(
                kind: .speechModel, state: .notice, title: title,
                detail: "\(language.displayName) is not available on this Mac"
            )
        case .failed(let message):
            return PreflightItem(
                kind: .speechModel, state: .notice, title: title,
                detail: "The download failed.", hint: message, actions: [.downloadSpeechModel]
            )
        }
    }

    private static func screenItem(_ access: ScreenAccess) -> PreflightItem {
        let title = "Screen (for the Screen key)"
        switch access {
        case .allowed:
            return PreflightItem(kind: .screen, state: .ok, title: title, detail: "Allowed")
        case .notAllowed:
            return PreflightItem(
                kind: .screen, state: .notice, title: title,
                detail: "Optional. Allow it now so the key does not stop you during a call.", actions: [.allowScreen]
            )
        case .requested:
            return PreflightItem(
                kind: .screen, state: .notice, title: title,
                detail: "Turn it on in System Settings, then reopen TaskBar after your next meeting.",
                actions: [.openScreenSettings]
            )
        }
    }

    public static let notSignedInDetail = "Not signed in: run `claude` in a terminal"

    private static func claudeItem(path: String?, signIn: ClaudeSignIn) -> PreflightItem {
        guard let path else {
            return PreflightItem(
                kind: .claudeCode, state: .notice, title: "Claude Code",
                detail: "Not found: answers are off, recording still works"
            )
        }
        switch signIn {
        case .signedOut:
            return PreflightItem(
                kind: .claudeCode, state: .notice, title: "Claude Code",
                detail: notSignedInDetail, actions: [.copySignInCommand]
            )
        case .signedIn:
            return PreflightItem(kind: .claudeCode, state: .ok, title: "Claude Code", detail: "Signed in")
        case .unknown:
            return PreflightItem(kind: .claudeCode, state: .ok, title: "Claude Code", detail: path)
        }
    }
}
