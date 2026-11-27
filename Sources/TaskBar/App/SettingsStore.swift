import Carbon.HIToolbox
import Foundation
import Observation
import TaskBarCore

/// A global keyboard shortcut: a virtual key code plus Carbon modifier flags.
struct KeyCombo: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32
    /// The key's printable name, captured when the shortcut was recorded.
    var keyLabel: String

    static let defaultToggle = KeyCombo(
        keyCode: UInt32(kVK_ANSI_T),
        modifiers: UInt32(controlKey | optionKey),
        keyLabel: "T"
    )

    static let defaultVoiceCapture = KeyCombo(
        keyCode: UInt32(kVK_ANSI_V),
        modifiers: UInt32(controlKey | optionKey),
        keyLabel: "V"
    )

    /// Human-readable form such as `⌃⌥T`.
    var display: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + keyLabel
    }
}

/// Which model rewrites text for "Tidy up".
enum PolisherPreference: String, CaseIterable, Identifiable, Sendable {
    case automatic, appleIntelligence, claude

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: "Automatic"
        case .appleIntelligence: "Apple Intelligence (on-device)"
        case .claude: "Claude via Claude Code"
        }
    }
}

/// User preferences, persisted in `UserDefaults`.
@MainActor
@Observable
final class SettingsStore {
    private enum Key {
        static let opensOnHover = "opensOnHover"
        static let disabledTabs = "disabledTabs"
        static let toggleShortcut = "toggleShortcut"
        static let voiceShortcut = "voiceShortcut"
        static let notifiesOnAttention = "notifiesOnAttention"
        static let calendarReminderMinutes = "calendarReminderMinutes"
        static let dictationLocale = "dictationLocale"
        static let polisherPreference = "polisherPreference"
        static let showsStoppedContainers = "showsStoppedContainers"
        static let keepsClipboardHistory = "keepsClipboardHistory"
        static let lastTab = "lastTab"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var opensOnHover: Bool {
        didSet { defaults.set(opensOnHover, forKey: Key.opensOnHover) }
    }

    /// Raw values of the tabs the user hid.
    var disabledTabs: Set<String> {
        didSet { defaults.set(Array(disabledTabs).sorted(), forKey: Key.disabledTabs) }
    }

    /// `nil` means the shortcut was cleared.
    var toggleShortcut: KeyCombo? {
        didSet { store(toggleShortcut, forKey: Key.toggleShortcut) }
    }

    var voiceShortcut: KeyCombo? {
        didSet { store(voiceShortcut, forKey: Key.voiceShortcut) }
    }

    var notifiesOnAttention: Bool {
        didSet { defaults.set(notifiesOnAttention, forKey: Key.notifiesOnAttention) }
    }

    /// Minutes before an event to send a reminder. `0` turns reminders off.
    var calendarReminderMinutes: Int {
        didSet { defaults.set(calendarReminderMinutes, forKey: Key.calendarReminderMinutes) }
    }

    /// BCP 47 identifier of the dictation language. Empty follows the system language.
    var dictationLocaleIdentifier: String {
        didSet { defaults.set(dictationLocaleIdentifier, forKey: Key.dictationLocale) }
    }

    var polisherPreference: PolisherPreference {
        didSet { defaults.set(polisherPreference.rawValue, forKey: Key.polisherPreference) }
    }

    var showsStoppedContainers: Bool {
        didSet { defaults.set(showsStoppedContainers, forKey: Key.showsStoppedContainers) }
    }

    /// Whether copied text is recorded in the clipboard history. Off stops the monitor at once.
    var keepsClipboardHistory: Bool {
        didSet { defaults.set(keepsClipboardHistory, forKey: Key.keepsClipboardHistory) }
    }

    var lastTab: AppTab {
        didSet { storeLastTab() }
    }

    /// The System segment the user left open, so the popover comes back to Ask as well.
    var lastSystemSection: SystemSection {
        didSet { storeLastTab() }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        opensOnHover = defaults.object(forKey: Key.opensOnHover) as? Bool ?? true
        disabledTabs = Set(defaults.stringArray(forKey: Key.disabledTabs) ?? [])
        toggleShortcut = Self.loadCombo(from: defaults, key: Key.toggleShortcut, fallback: .defaultToggle)
        voiceShortcut = Self.loadCombo(from: defaults, key: Key.voiceShortcut, fallback: .defaultVoiceCapture)
        notifiesOnAttention = defaults.bool(forKey: Key.notifiesOnAttention)
        calendarReminderMinutes = defaults.integer(forKey: Key.calendarReminderMinutes)
        dictationLocaleIdentifier = defaults.string(forKey: Key.dictationLocale) ?? ""
        polisherPreference = defaults.string(forKey: Key.polisherPreference)
            .flatMap(PolisherPreference.init(rawValue:)) ?? .automatic
        showsStoppedContainers = defaults.bool(forKey: Key.showsStoppedContainers)
        keepsClipboardHistory = defaults.object(forKey: Key.keepsClipboardHistory) as? Bool ?? true
        // Ask used to be a tab, and its raw value may still be stored as the last one.
        let storedTab = defaults.string(forKey: Key.lastTab)
        if storedTab == Self.legacyAskTab {
            lastTab = .system
            lastSystemSection = .ask
        } else {
            lastTab = storedTab.flatMap(AppTab.init(rawValue:)) ?? .tasks
            lastSystemSection = .overview
        }
    }

    /// The one `lastTab` entry holds both values, written the way the previous version wrote it
    /// (System with Ask open is `"ask"`), so going back to an older build still opens somewhere sensible.
    private func storeLastTab() {
        let isAsk = lastTab == .system && lastSystemSection == .ask
        defaults.set(isAsk ? Self.legacyAskTab : lastTab.rawValue, forKey: Key.lastTab)
    }

    private static let legacyAskTab = "ask"

    // MARK: Tabs

    /// Whether the tab is shown: available on this Mac and not hidden by the user.
    func isEnabled(_ tab: AppTab) -> Bool {
        tab.isAvailable && !disabledTabs.contains(tab.rawValue)
    }

    func setEnabled(_ isEnabled: Bool, for tab: AppTab) {
        if isEnabled {
            disabledTabs.remove(tab.rawValue)
        } else if enabledTabs.count > 1 {
            // At least one tab must remain, or the popover would be empty.
            disabledTabs.insert(tab.rawValue)
        }
    }

    var enabledTabs: [AppTab] {
        AppTab.allCases.filter(isEnabled)
    }

    /// The ⌘ digit that selects the tab, which is its place among the enabled tabs. Only the
    /// first nine have one.
    func shortcutNumber(for tab: AppTab) -> Int? {
        guard let index = enabledTabs.firstIndex(of: tab), index < 9 else { return nil }
        return index + 1
    }

    // MARK: System segments

    func isShown(_ section: SystemSection) -> Bool {
        guard let key = section.disabledKey else { return true }
        return !disabledTabs.contains(key)
    }

    func setShown(_ isShown: Bool, section: SystemSection) {
        guard let key = section.disabledKey else { return }
        if isShown {
            disabledTabs.remove(key)
        } else {
            disabledTabs.insert(key)
        }
    }

    /// The segments the System tab offers. Without Ask there is nothing to choose between.
    var systemSections: [SystemSection] {
        SystemSection.allCases.filter(isShown)
    }

    /// The segment to show for a selection, falling back to Overview when it has been hidden.
    func visibleSystemSection(for selection: SystemSection) -> SystemSection {
        isShown(selection) ? selection : .overview
    }

    /// The tab to show for a selection: the selection itself, or the first enabled tab when
    /// the selected one has been hidden.
    func visibleTab(for selection: AppTab) -> AppTab {
        isEnabled(selection) ? selection : enabledTabs.first ?? .tasks
    }

    /// The locale used for dictation: the chosen one, else the first preferred language the speech
    /// engine supports, else the current locale.
    var dictationLocale: Locale {
        if !dictationLocaleIdentifier.isEmpty {
            return Locale(identifier: dictationLocaleIdentifier)
        }
        let resolved = DictationLocaleResolver.resolve(
            preferred: Locale.preferredLanguages,
            supported: Dictation.supportedLocaleIdentifiers
        )
        return resolved.map { Locale(identifier: $0) } ?? .current
    }

    // MARK: Shortcut persistence

    /// A cleared shortcut is stored as empty data, to tell it apart from "never configured".
    private func store(_ combo: KeyCombo?, forKey key: String) {
        let data = combo.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        defaults.set(data, forKey: key)
    }

    private static func loadCombo(from defaults: UserDefaults, key: String, fallback: KeyCombo) -> KeyCombo? {
        guard let data = defaults.data(forKey: key) else { return fallback }
        return try? JSONDecoder().decode(KeyCombo.self, from: data)
    }
}
