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

    static let defaultScreenRecording = KeyCombo(
        keyCode: UInt32(kVK_ANSI_R),
        modifiers: UInt32(controlKey | optionKey),
        keyLabel: "R"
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
        static let meetingLanguage = "meetingLanguage"
        static let meetingAnswerLanguage = "meetingAnswerLanguage"
        /// The one "Default model" earlier versions stored. Read once and removed (see `init`).
        static let legacyMeetingModel = "meetingModel"
        static let meetingLiveModel = "meetingLiveModel"
        static let meetingSummaryModel = "meetingSummaryModel"
        static let summarizesOnStop = "summarizesOnStop"
        static let startsRecordingWhenPanelOpens = "startsRecordingWhenPanelOpens"
        static let answersQuestionsAutomatically = "answersQuestionsAutomatically"
        static let meetingsFolderPath = "meetingsFolderPath"
        static let panelDisplayPreference = "panelDisplayPreference"
        static let panelTextSize = "panelTextSize"
        static let showsMeetingTimerInMenuBar = "showsMeetingTimerInMenuBar"
        static let lastMeetingPresetID = "lastMeetingPresetID"
        static let screenRecordingShortcut = "screenRecordingShortcut"
        static let screenRecordingPauseShortcut = "screenRecordingPauseShortcut"
        static let screenRecordingCountdown = "screenRecordingCountdown"
        static let recordingPlayerWidth = "recordingPlayerWidth"
        static let recordingPlayerHeight = "recordingPlayerHeight"
        static let screenRecordingsFolderPath = "screenRecordingsFolderPath"
        static let screenRecordingDetail = "screenRecordingDetail"
        static let screenRecordingCodec = "screenRecordingCodec"
        static let screenRecordingFrameRate = "screenRecordingFrameRate"
        static let screenRecordingShowsPointer = "screenRecordingShowsPointer"
        static let screenRecordingIncludesOwnWindows = "screenRecordingIncludesOwnWindows"
        static let screenRecordingRevealsInFinder = "screenRecordingRevealsInFinder"
        static let screenPickerMemory = "screenPickerMemory"
        static let screenRecordingMicrophone = "screenRecordingMicrophone"
        static let screenRecordingMacAudio = "screenRecordingMacAudio"
        static let remindsOfDueTasks = "remindsOfDueTasks"
        static let dueTaskReminderMinute = "dueTaskReminderMinute"
        static let improvesTextWithWhisper = "improvesTextWithWhisper"
        static let whisperServerPath = "whisperServerPath"
        static let whisperModelPath = "whisperModelPath"

        static func shortcut(_ shortcut: MeetingShortcut) -> String { "meetingShortcut.\(shortcut.rawValue)" }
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

    // MARK: Task reminders

    /// Whether a task with a due date reminds the person with a notification. On by default: it
    /// sends nothing anywhere, the system delivers it on this Mac.
    var remindsOfDueTasks: Bool {
        didSet { defaults.set(remindsOfDueTasks, forKey: Key.remindsOfDueTasks) }
    }

    /// Minutes after midnight a task due on a day, with no time, reminds at.
    var dueTaskReminderMinute: Int {
        didSet { defaults.set(dueTaskReminderMinute, forKey: Key.dueTaskReminderMinute) }
    }

    /// What the reminders are worked out from.
    var taskReminderSettings: TaskReminderSettings {
        TaskReminderSettings(isEnabled: remindsOfDueTasks, allDayMinute: dueTaskReminderMinute)
    }

    // MARK: Whisper

    /// Whisper rewrites finished speech a moment after Apple's recogniser wrote it, for meetings and
    /// for dictation. Off unless the person turns it on, and it can only run once `whisper-server`
    /// and a model are on this Mac (`SpeechRefinementModel`).
    var improvesTextWithWhisper: Bool {
        didSet { defaults.set(improvesTextWithWhisper, forKey: Key.improvesTextWithWhisper) }
    }

    /// A `whisper-server` the person chose. Empty looks in the usual places.
    var whisperServerPath: String {
        didSet { defaults.set(whisperServerPath, forKey: Key.whisperServerPath) }
    }

    /// A model file the person chose. Empty uses the one TaskBar downloaded, if there is one.
    var whisperModelPath: String {
        didSet { defaults.set(whisperModelPath, forKey: Key.whisperModelPath) }
    }

    // MARK: Screen recording

    /// `nil` means the shortcut was cleared. It is always registered, like the two above.
    var screenRecordingShortcut: KeyCombo? {
        didSet { store(screenRecordingShortcut, forKey: Key.screenRecordingShortcut) }
    }

    /// Pauses or resumes the screen recording. `nil`, which is what it starts as, means no key: it is
    /// registered when the person records one.
    var screenRecordingPauseShortcut: KeyCombo? {
        didSet { store(screenRecordingPauseShortcut, forKey: Key.screenRecordingPauseShortcut) }
    }

    /// How long a number counts down before a recording starts. Off unless the person turns it on.
    var screenRecordingCountdown: RecordingCountdown {
        didSet { defaults.set(screenRecordingCountdown.rawValue, forKey: Key.screenRecordingCountdown) }
    }

    /// The size the person last gave the window that plays a recording from the transcript, in points
    /// of its content. Not a preference to be edited: it has no row in Settings. Nil until it was resized.
    var recordingPlayerSize: CGSize? {
        get {
            let width = defaults.double(forKey: Key.recordingPlayerWidth)
            let height = defaults.double(forKey: Key.recordingPlayerHeight)
            return width > 0 && height > 0 ? CGSize(width: width, height: height) : nil
        }
        set {
            defaults.set(newValue?.width ?? 0, forKey: Key.recordingPlayerWidth)
            defaults.set(newValue?.height ?? 0, forKey: Key.recordingPlayerHeight)
        }
    }

    /// Where recordings made on their own are saved. Empty is the default folder,
    /// `~/Movies/TaskBar Recordings`.
    var screenRecordingsFolderPath: String {
        didSet { defaults.set(screenRecordingsFolderPath, forKey: Key.screenRecordingsFolderPath) }
    }

    var screenRecordingDetail: ScreenRecordingOptions.Detail {
        didSet { defaults.set(screenRecordingDetail.rawValue, forKey: Key.screenRecordingDetail) }
    }

    var screenRecordingCodec: ScreenRecordingOptions.Codec {
        didSet { defaults.set(screenRecordingCodec.rawValue, forKey: Key.screenRecordingCodec) }
    }

    /// 15, 30 or 60 (`ScreenRecordingPreferences.frameRates`).
    var screenRecordingFrameRate: Int {
        didSet { defaults.set(screenRecordingFrameRate, forKey: Key.screenRecordingFrameRate) }
    }

    var screenRecordingShowsPointer: Bool {
        didSet { defaults.set(screenRecordingShowsPointer, forKey: Key.screenRecordingShowsPointer) }
    }

    /// The popover and the meeting panel are left out of display and region recordings unless this is on.
    var screenRecordingIncludesOwnWindows: Bool {
        didSet { defaults.set(screenRecordingIncludesOwnWindows, forKey: Key.screenRecordingIncludesOwnWindows) }
    }

    var screenRecordingRevealsInFinder: Bool {
        didSet { defaults.set(screenRecordingRevealsInFinder, forKey: Key.screenRecordingRevealsInFinder) }
    }

    /// What the picker kept from its last opening: the mode and the last region. Not a preference
    /// to be edited, so it has no row in Settings.
    var screenPickerMemory: CaptureSelection.Memory {
        didSet { defaults.set(screenPickerMemory.storedData, forKey: Key.screenPickerMemory) }
    }

    /// The two switches of the picker, as the person left them.
    var screenRecordingMicrophone: Bool {
        didSet { defaults.set(screenRecordingMicrophone, forKey: Key.screenRecordingMicrophone) }
    }

    var screenRecordingMacAudio: Bool {
        didSet { defaults.set(screenRecordingMacAudio, forKey: Key.screenRecordingMacAudio) }
    }

    /// What Settings says about how a recording is made.
    var screenRecordingPreferences: ScreenRecordingPreferences {
        ScreenRecordingPreferences(
            codec: screenRecordingCodec,
            detail: screenRecordingDetail,
            framesPerSecond: screenRecordingFrameRate,
            showsCursor: screenRecordingShowsPointer,
            includesOwnWindows: screenRecordingIncludesOwnWindows,
            revealsInFinder: screenRecordingRevealsInFinder
        )
    }

    /// The folder recordings made on their own are saved in: the one chosen in Settings, else `defaultFolder`.
    func recordingsDirectory(default defaultFolder: URL) -> URL {
        let path = screenRecordingsFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return defaultFolder }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    // MARK: Meetings

    /// The language people speak in meetings, which the recogniser listens for.
    var meetingLanguage: MeetingLanguage {
        didSet { defaults.set(meetingLanguage.rawValue, forKey: Key.meetingLanguage) }
    }

    var meetingAnswerLanguage: MeetingAnswerLanguage {
        didSet { defaults.set(meetingAnswerLanguage.rawValue, forKey: Key.meetingAnswerLanguage) }
    }

    /// The model a meeting answers with while it runs. Each meeting can use another (see
    /// `MeetingDraft.model`), and it can be changed while the meeting runs.
    var meetingLiveModel: MeetingModelChoice {
        didSet { defaults.set(meetingLiveModel.storedValue, forKey: Key.meetingLiveModel) }
    }

    /// The model for the summary and for the questions asked after a meeting, read when it starts.
    var meetingSummaryModel: MeetingModelChoice {
        didSet { defaults.set(meetingSummaryModel.storedValue, forKey: Key.meetingSummaryModel) }
    }

    /// Write the summary when the recording stops.
    var summarizesOnStop: Bool {
        didSet { defaults.set(summarizesOnStop, forKey: Key.summarizesOnStop) }
    }

    /// Opening the panel with its shortcut then starts recording at once.
    var startsRecordingWhenPanelOpens: Bool {
        didSet { defaults.set(startsRecordingWhenPanelOpens, forKey: Key.startsRecordingWhenPanelOpens) }
    }

    /// Meetings start with the assistant answering the other side's questions by itself. Off unless
    /// the person turns it on: it uses the live model on every question that is asked.
    var answersQuestionsAutomatically: Bool {
        didSet { defaults.set(answersQuestionsAutomatically, forKey: Key.answersQuestionsAutomatically) }
    }

    /// Where meetings are saved. Empty is the default folder, `~/TaskBar Meetings`.
    var meetingsFolderPath: String {
        didSet { defaults.set(meetingsFolderPath, forKey: Key.meetingsFolderPath) }
    }

    var panelDisplayPreference: PanelDisplayPreference {
        didSet { defaults.set(panelDisplayPreference.storedValue, forKey: Key.panelDisplayPreference) }
    }

    var panelTextSize: PanelTextSize {
        didSet { defaults.set(panelTextSize.rawValue, forKey: Key.panelTextSize) }
    }

    var showsMeetingTimerInMenuBar: Bool {
        didSet { defaults.set(showsMeetingTimerInMenuBar, forKey: Key.showsMeetingTimerInMenuBar) }
    }

    /// The preset the last meeting used, which the next one starts with. Nil is "None".
    var lastMeetingPresetID: UUID? {
        didSet { defaults.set(lastMeetingPresetID?.uuidString, forKey: Key.lastMeetingPresetID) }
    }

    /// `nil` means the shortcut is cleared (or, for the six without a default, not set yet).
    var meetingPanelShortcut: KeyCombo? { didSet { store(meetingPanelShortcut, for: .panel) } }
    var answerShortcut: KeyCombo? { didSet { store(answerShortcut, for: .answer) } }
    var sayShortcut: KeyCombo? { didSet { store(sayShortcut, for: .say) } }
    var screenShortcut: KeyCombo? { didSet { store(screenShortcut, for: .screen) } }
    var recapShortcut: KeyCombo? { didSet { store(recapShortcut, for: .recap) } }
    var askShortcut: KeyCombo? { didSet { store(askShortcut, for: .ask) } }
    var copyAnswerShortcut: KeyCombo? { didSet { store(copyAnswerShortcut, for: .copyAnswer) } }
    var previousAnswerShortcut: KeyCombo? { didSet { store(previousAnswerShortcut, for: .previousAnswer) } }
    var nextAnswerShortcut: KeyCombo? { didSet { store(nextAnswerShortcut, for: .nextAnswer) } }
    var microphoneShortcut: KeyCombo? { didSet { store(microphoneShortcut, for: .microphone) } }
    var recordShortcut: KeyCombo? { didSet { store(recordShortcut, for: .record) } }
    var pauseShortcut: KeyCombo? { didSet { store(pauseShortcut, for: .pause) } }
    var movePanelShortcut: KeyCombo? { didSet { store(movePanelShortcut, for: .movePanel) } }

    func shortcut(for shortcut: MeetingShortcut) -> KeyCombo? {
        switch shortcut {
        case .panel: meetingPanelShortcut
        case .answer: answerShortcut
        case .say: sayShortcut
        case .screen: screenShortcut
        case .recap: recapShortcut
        case .ask: askShortcut
        case .copyAnswer: copyAnswerShortcut
        case .previousAnswer: previousAnswerShortcut
        case .nextAnswer: nextAnswerShortcut
        case .microphone: microphoneShortcut
        case .record: recordShortcut
        case .pause: pauseShortcut
        case .movePanel: movePanelShortcut
        }
    }

    func setShortcut(_ combo: KeyCombo?, for shortcut: MeetingShortcut) {
        switch shortcut {
        case .panel: meetingPanelShortcut = combo
        case .answer: answerShortcut = combo
        case .say: sayShortcut = combo
        case .screen: screenShortcut = combo
        case .recap: recapShortcut = combo
        case .ask: askShortcut = combo
        case .copyAnswer: copyAnswerShortcut = combo
        case .previousAnswer: previousAnswerShortcut = combo
        case .nextAnswer: nextAnswerShortcut = combo
        case .microphone: microphoneShortcut = combo
        case .record: recordShortcut = combo
        case .pause: pauseShortcut = combo
        case .movePanel: movePanelShortcut = combo
        }
    }

    /// The folder meetings are saved in: the one chosen in Settings, else `defaultFolder`.
    func meetingsDirectory(default defaultFolder: URL) -> URL {
        let path = meetingsFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return defaultFolder }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// Portuguese when the system prefers it, English otherwise: the two languages meetings support.
    static var systemMeetingLanguage: MeetingLanguage {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("pt") == true ? .portugueseBrazil : .englishUS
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
        meetingLanguage = defaults.string(forKey: Key.meetingLanguage)
            .flatMap(MeetingLanguage.init(rawValue:)) ?? Self.systemMeetingLanguage
        meetingAnswerLanguage = defaults.string(forKey: Key.meetingAnswerLanguage)
            .flatMap(MeetingAnswerLanguage.init(rawValue:)) ?? .meeting
        // The aliases earlier versions stored (`haiku`, `sonnet`, `opus`) read as models of their own.
        let models = MeetingModelDefaults.resolve(
            legacy: defaults.string(forKey: Key.legacyMeetingModel),
            live: defaults.string(forKey: Key.meetingLiveModel),
            summary: defaults.string(forKey: Key.meetingSummaryModel)
        )
        meetingLiveModel = models.live
        meetingSummaryModel = models.summary
        // The earlier single default now lives in the summary row; the two keys are the truth from here on.
        if defaults.object(forKey: Key.legacyMeetingModel) != nil {
            defaults.set(models.summary.storedValue, forKey: Key.meetingSummaryModel)
            defaults.removeObject(forKey: Key.legacyMeetingModel)
        }
        summarizesOnStop = defaults.object(forKey: Key.summarizesOnStop) as? Bool ?? true
        startsRecordingWhenPanelOpens = defaults.bool(forKey: Key.startsRecordingWhenPanelOpens)
        answersQuestionsAutomatically = defaults.bool(forKey: Key.answersQuestionsAutomatically)
        meetingsFolderPath = defaults.string(forKey: Key.meetingsFolderPath) ?? ""
        panelDisplayPreference = PanelDisplayPreference(storedValue: defaults.string(forKey: Key.panelDisplayPreference) ?? "")
        panelTextSize = defaults.string(forKey: Key.panelTextSize).flatMap(PanelTextSize.init(rawValue:)) ?? .medium
        showsMeetingTimerInMenuBar = defaults.bool(forKey: Key.showsMeetingTimerInMenuBar)
        lastMeetingPresetID = defaults.string(forKey: Key.lastMeetingPresetID).flatMap(UUID.init(uuidString:))
        meetingPanelShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.panel), fallback: MeetingShortcut.panel.defaultCombo)
        answerShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.answer), fallback: MeetingShortcut.answer.defaultCombo)
        sayShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.say), fallback: MeetingShortcut.say.defaultCombo)
        screenShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.screen), fallback: MeetingShortcut.screen.defaultCombo)
        recapShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.recap), fallback: MeetingShortcut.recap.defaultCombo)
        askShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.ask), fallback: MeetingShortcut.ask.defaultCombo)
        copyAnswerShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.copyAnswer), fallback: MeetingShortcut.copyAnswer.defaultCombo)
        previousAnswerShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.previousAnswer), fallback: MeetingShortcut.previousAnswer.defaultCombo)
        nextAnswerShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.nextAnswer), fallback: MeetingShortcut.nextAnswer.defaultCombo)
        microphoneShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.microphone), fallback: MeetingShortcut.microphone.defaultCombo)
        recordShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.record), fallback: MeetingShortcut.record.defaultCombo)
        pauseShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.pause), fallback: MeetingShortcut.pause.defaultCombo)
        movePanelShortcut = Self.loadCombo(from: defaults, key: Key.shortcut(.movePanel), fallback: MeetingShortcut.movePanel.defaultCombo)
        screenRecordingShortcut = Self.loadCombo(from: defaults, key: Key.screenRecordingShortcut, fallback: .defaultScreenRecording)
        screenRecordingPauseShortcut = Self.loadCombo(from: defaults, key: Key.screenRecordingPauseShortcut, fallback: nil)
        screenRecordingCountdown = RecordingCountdown(stored: defaults.integer(forKey: Key.screenRecordingCountdown))
        screenRecordingsFolderPath = defaults.string(forKey: Key.screenRecordingsFolderPath) ?? ""
        screenRecordingDetail = defaults.string(forKey: Key.screenRecordingDetail)
            .flatMap(ScreenRecordingOptions.Detail.init(rawValue:)) ?? .sharp
        screenRecordingCodec = defaults.string(forKey: Key.screenRecordingCodec)
            .flatMap(ScreenRecordingOptions.Codec.init(rawValue:)) ?? .h264
        screenRecordingFrameRate = ScreenRecordingPreferences.frameRate(from: defaults.integer(forKey: Key.screenRecordingFrameRate))
        screenRecordingShowsPointer = defaults.object(forKey: Key.screenRecordingShowsPointer) as? Bool ?? true
        screenRecordingIncludesOwnWindows = defaults.bool(forKey: Key.screenRecordingIncludesOwnWindows)
        screenRecordingRevealsInFinder = defaults.object(forKey: Key.screenRecordingRevealsInFinder) as? Bool ?? true
        screenPickerMemory = CaptureSelection.Memory(storedData: defaults.data(forKey: Key.screenPickerMemory))
        screenRecordingMicrophone = defaults.object(forKey: Key.screenRecordingMicrophone) as? Bool ?? true
        screenRecordingMacAudio = defaults.object(forKey: Key.screenRecordingMacAudio) as? Bool ?? true
        remindsOfDueTasks = defaults.object(forKey: Key.remindsOfDueTasks) as? Bool ?? true
        dueTaskReminderMinute = defaults.object(forKey: Key.dueTaskReminderMinute) as? Int
            ?? TaskReminderSettings.defaultAllDayMinute
        improvesTextWithWhisper = defaults.bool(forKey: Key.improvesTextWithWhisper)
        whisperServerPath = defaults.string(forKey: Key.whisperServerPath) ?? ""
        whisperModelPath = defaults.string(forKey: Key.whisperModelPath) ?? ""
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

    private func store(_ combo: KeyCombo?, for shortcut: MeetingShortcut) {
        store(combo, forKey: Key.shortcut(shortcut))
    }

    private static func loadCombo(from defaults: UserDefaults, key: String, fallback: KeyCombo?) -> KeyCombo? {
        guard let data = defaults.data(forKey: key) else { return fallback }
        return try? JSONDecoder().decode(KeyCombo.self, from: data)
    }
}
