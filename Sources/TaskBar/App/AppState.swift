import Foundation
import Observation
import TaskBarCore

/// The sections of the popover. The declaration order is the order of the rail and of ⌘1…⌘9.
enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case tasks, notes, links, clipboard, agents, meetings, git, calendar, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tasks: "Tasks"
        case .notes: "Notes"
        case .links: "Links"
        case .clipboard: "Clipboard"
        case .agents: "Agents"
        case .meetings: "Meetings"
        case .git: "Git"
        case .calendar: "Calendar"
        case .system: "System"
        }
    }

    var symbol: String {
        switch self {
        case .tasks: "checklist"
        case .notes: "note.text"
        case .links: "bookmark"
        case .clipboard: "doc.on.clipboard"
        case .agents: "sparkles"
        case .meetings: "waveform"
        case .git: "arrow.triangle.branch"
        case .calendar: "calendar"
        case .system: "gauge.with.dots.needle.50percent"
        }
    }

    /// Which cluster of the rail the tab belongs to.
    var group: TabGroup {
        switch self {
        case .tasks, .notes: .capture
        case .links, .clipboard: .grab
        case .agents, .meetings: .claude
        case .git, .calendar, .system: .dashboards
        }
    }

    /// Whether this Mac can show the tab at all. Meetings needs the on-device speech engine that
    /// ships with macOS 26, but the tab also holds the screen recorder's controls, which need macOS 15:
    /// from there it is shown, and says what the rest needs. Every other tab works on the minimum
    /// supported system.
    var isAvailable: Bool {
        switch self {
        case .meetings:
            if #available(macOS 15, *) { true } else { false }
        default:
            true
        }
    }
}

/// The rail draws a hairline between neighbouring groups.
enum TabGroup: CaseIterable, Sendable {
    /// Things you write down.
    case capture
    /// Things you collect from elsewhere.
    case grab
    /// Everything that talks to Claude.
    case claude
    /// Read-only views of the machine and its repositories.
    case dashboards
}

/// The two screens inside the System tab.
enum SystemSection: String, CaseIterable, Identifiable, Sendable {
    case overview, ask

    var id: String { rawValue }

    var label: String {
        switch self {
        case .overview: "Overview"
        case .ask: "Ask"
        }
    }

    /// The entry in `SettingsStore.disabledTabs` that hides this segment. Ask used to be a tab of
    /// its own, so users who hid it already have this string stored; reading and writing the same
    /// one means no settings migration is needed.
    var disabledKey: String? {
        switch self {
        case .overview: nil
        case .ask: "ask"
        }
    }
}

/// What the menu bar icon should signal.
enum BadgeState: Equatable, Sendable {
    case none
    /// Agents blocked on the user.
    case attention(Int)
    /// Agents that finished a turn nobody has looked at.
    case finished(Int)
}

/// Everything the menu bar icon can signal at once: whether a meeting records, how long, and what
/// the agents need. Composed by the app environment from the agents and the meetings.
struct StatusItemState: Equatable, Sendable {
    /// Where the meeting is. The symbol follows it (`MeetingPhase.statusSymbol`, which is tested),
    /// and so does what the icon says to VoiceOver.
    var phase = MeetingPhase.idle
    /// The recorded time, when the user asked for it in the menu bar.
    var timerText: String?
    var badge = BadgeState.none
    /// A meeting finished and its tab has not been opened since: a green dot, unless an agent
    /// already has the badge's place.
    var hasUnseenMeeting = false
    /// An answer arrived during a meeting while the panel was away: a blue dot beside whatever else
    /// the title shows, until the panel is shown. It means nothing to people watching a shared screen.
    var hasUnseenAnswer = false
    /// A screen recording runs and its own icon cannot be seen (a crowded menu bar, the notch): a
    /// monochrome mark beside the symbol keeps the recording from being invisible.
    var showsScreenRecordingMark = false
}

/// Transient UI state shared across the popover.
@MainActor
@Observable
final class AppState {
    var selectedTab: AppTab = .tasks
    var systemSection: SystemSection = .overview
    var isPinned = false
    var isSearching = false
    var searchQuery = ""
    var isShowingSettings = false
    /// Mirrors whether the popover is on screen, so views can pause work while hidden.
    var isPanelVisible = false
    /// Incremented to ask the visible screen to focus its main text field.
    private(set) var focusRequest = 0
    /// Short confirmation shown at the bottom of the popover.
    private(set) var toast: String?

    /// While positive, the popover stays open even if it loses focus. Used around system
    /// permission prompts, which would otherwise dismiss it.
    @ObservationIgnored private(set) var holdOpenCount = 0
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    func requestPrimaryFocus() {
        focusRequest += 1
    }

    func select(_ tab: AppTab) {
        isShowingSettings = false
        // The rail stays visible while searching, so picking a destination ends the search.
        if isSearching { endSearch() }
        selectedTab = tab
    }

    /// Opens System on the given segment.
    func showSystem(_ section: SystemSection = .overview) {
        systemSection = section
        select(.system)
    }

    func beginSearch() {
        isShowingSettings = false
        isSearching = true
        requestPrimaryFocus()
    }

    func endSearch() {
        isSearching = false
        searchQuery = ""
    }

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    /// Keeps the popover open for the duration of `operation`.
    func holdingOpen<Result>(_ operation: () async -> Result) async -> Result {
        holdOpenCount += 1
        defer { holdOpenCount -= 1 }
        return await operation()
    }
}
