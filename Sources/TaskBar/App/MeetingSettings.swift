import Carbon.HIToolbox
import CoreGraphics
import Foundation
import TaskBarCore

/// The language the assistant answers in, as the user chooses it in Settings.
enum MeetingAnswerLanguage: String, CaseIterable, Identifiable, Sendable {
    /// Whatever the meeting is spoken in.
    case meeting
    case portuguese
    case english

    var id: String { rawValue }

    var label: String {
        switch self {
        case .meeting: "Meeting language"
        case .portuguese: "Português"
        case .english: "English"
        }
    }

    func resolved(spoken: MeetingLanguage) -> MeetingLanguage {
        switch self {
        case .meeting: spoken
        case .portuguese: .portugueseBrazil
        case .english: .englishUS
        }
    }
}

/// Which Claude model answers during meetings, named by what it is good for. The raw value is the
/// alias the CLI takes, so it keeps pointing at the current model of each size.
enum MeetingModel: String, CaseIterable, Identifiable, Sendable {
    case haiku
    case sonnet
    case opus

    var id: String { rawValue }

    var label: String {
        switch self {
        case .haiku: "Fast"
        case .sonnet: "Balanced"
        case .opus: "Best"
        }
    }
}

/// How soon the recogniser shows words, against how sure it is of them.
enum TranscriptionSpeed: String, CaseIterable, Identifiable, Sendable {
    /// Words appear about a second after they are said, with a few more mistakes.
    case faster
    /// The recogniser waits for more context before it commits to a word.
    case moreAccurate

    var id: String { rawValue }

    var label: String {
        switch self {
        case .faster: "Faster"
        case .moreAccurate: "More accurate"
        }
    }

    /// What the choice costs and buys, written as measured on a Mac (see `AnalyzerPipeline`).
    static let explanation = "Faster shows words about a second after they are said. More accurate can take ten seconds or more in Portuguese."
}

enum PanelTextSize: String, CaseIterable, Identifiable, Sendable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var label: String {
        switch self {
        case .small: "S"
        case .medium: "M"
        case .large: "L"
        }
    }

    /// The first line of an answer: S 15, M 17, L 20.
    var headlinePointSize: CGFloat {
        switch self {
        case .small: 15
        case .medium: 17
        case .large: 20
        }
    }

    /// Answer body and bullets: S 13, M 15, L 17.
    var bodyPointSize: CGFloat {
        switch self {
        case .small: 13
        case .medium: 15
        case .large: 17
        }
    }
}

enum PanelOpacity: String, CaseIterable, Identifiable, Sendable {
    case solid
    case eightyFive
    case seventy

    var id: String { rawValue }

    var label: String {
        switch self {
        case .solid: "Solid"
        case .eightyFive: "85%"
        case .seventy: "70%"
        }
    }

    var value: Double {
        switch self {
        case .solid: 1
        case .eightyFive: 0.85
        case .seventy: 0.70
        }
    }
}

/// Where the panel goes, as the user chooses it in Settings ("Keep the panel on").
enum PanelDisplayPreference: Equatable, Sendable {
    /// The built-in display when there is more than one, the only display otherwise.
    case automatic
    /// Wherever the user last left it.
    case whereILeftIt
    /// A display by its identifier.
    case display(String)

    init(storedValue: String) {
        switch storedValue {
        case "", "automatic": self = .automatic
        case "remembered": self = .whereILeftIt
        default: self = .display(storedValue)
        }
    }

    var storedValue: String {
        switch self {
        case .automatic: "automatic"
        case .whereILeftIt: "remembered"
        case .display(let id): id
        }
    }
}

/// The meeting shortcuts. The panel one is always registered; the five actions only while a
/// meeting records; the last three have no default key and are registered when the user sets one.
enum MeetingShortcut: String, CaseIterable, Identifiable, Sendable {
    case panel
    case answer
    case say
    case screen
    case recap
    case ask
    case record
    case pause
    case movePanel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .panel: "Show or hide the meeting panel"
        case .answer: "Answer"
        case .say: "What do I say"
        case .screen: "Screen: screenshot and answer"
        case .recap: "Catch me up"
        case .ask: "Ask: focus the panel's field"
        case .record: "Start or stop recording"
        case .pause: "Pause or resume"
        case .movePanel: "Move the panel to the other display"
        }
    }

    /// Captured system-wide only while a meeting is being recorded.
    var isMeetingOnly: Bool {
        switch self {
        case .answer, .say, .screen, .recap, .ask: true
        default: false
        }
    }

    var slot: HotKeyManager.Slot {
        switch self {
        case .panel: .meetingPanel
        case .answer: .answer
        case .say: .say
        case .screen: .screen
        case .recap: .recap
        case .ask: .ask
        case .record: .recordToggle
        case .pause: .pauseToggle
        case .movePanel: .movePanel
        }
    }

    /// The key the shortcut starts with; nil for the three that are unbound until the user binds them.
    var defaultCombo: KeyCombo? {
        let modifiers = UInt32(controlKey | optionKey)
        func combo(_ code: Int, _ label: String) -> KeyCombo {
            KeyCombo(keyCode: UInt32(code), modifiers: modifiers, keyLabel: label)
        }
        switch self {
        case .panel: return combo(kVK_ANSI_M, "M")
        case .answer: return combo(kVK_ANSI_A, "A")
        case .say: return combo(kVK_ANSI_W, "W")
        case .screen: return combo(kVK_ANSI_S, "S")
        case .recap: return combo(kVK_ANSI_Z, "Z")
        case .ask: return combo(kVK_ANSI_Q, "Q")
        case .record, .pause, .movePanel: return nil
        }
    }
}
