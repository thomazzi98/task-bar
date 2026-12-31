import SwiftUI
import TaskBarCore

/// App-level actions that views trigger without knowing who performs them.
struct AppActions {
    var quit: @MainActor () -> Void = {}
    var openTaskBoard: @MainActor () -> Void = {}
    var revealDataFolder: @MainActor () -> Void = {}
    var requestNotificationPermission: @MainActor () -> Void = {}
}

private struct AppActionsKey: EnvironmentKey {
    static let defaultValue = AppActions()
}

extension EnvironmentValues {
    var appActions: AppActions {
        get { self[AppActionsKey.self] }
        set { self[AppActionsKey.self] = newValue }
    }
}

/// The popover's layout: a rail of destinations on the left and, beside it, a content column
/// holding the selected screen between the next-event strip and a status footer.
struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(SettingsStore.self) private var settings
    @Environment(AgendaViewModel.self) private var agenda
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(ScreenRecordingViewModel.self) private var screenRecording
    /// How many times Return was pressed in the search field. Each opens the first result.
    @State private var searchSubmissions = 0

    var body: some View {
        let showsRecordingStrip = meetings.phase.isLive && !isShowingLiveCard
        // With no meeting to show, a screen recording that runs has the strip, unless its own card is in view.
        let showsScreenStrip = !meetings.phase.isLive && screenRecording.phase.showsStopControl && !isShowingScreenCard
        let showsEventStrip = !meetings.phase.isLive && !showsScreenStrip && nextEvent != nil
        HStack(spacing: 0) {
            SideRail(activeTab: activeTab)

            VStack(spacing: 0) {
                if appState.isSearching {
                    SearchBar { searchSubmissions += 1 }
                }
                // A recording is never out of sight: its strip takes the next event's place on every tab.
                if showsRecordingStrip {
                    RecordingStrip()
                } else if showsScreenStrip {
                    ScreenRecordingStrip()
                } else if !meetings.phase.isLive, let event = nextEvent {
                    NextEventStrip(event: event, now: agenda.clock)
                }
                // With nothing above it, a rule would only sit against the popover's edge.
                if appState.isSearching || showsEventStrip || showsRecordingStrip || showsScreenStrip {
                    Divider().opacity(0.6)
                }
                if let problem = screenRecording.problem {
                    ScreenRecordingProblemBanner(problem: problem)
                    Divider().opacity(0.6)
                }

                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider().opacity(0.6)
                FooterBar()
            }
            .frame(width: Design.contentWidth)
            .animation(.easeOut(duration: 0.15), value: appState.isSearching)
        }
        .frame(width: Design.panelWidth)
        .overlay(alignment: .bottom) { toast }
        .animation(.easeOut(duration: 0.18), value: appState.toast)
        .overlay(
            RoundedRectangle(cornerRadius: PopoverPanel.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
        )
    }

    private var activeTab: AppTab {
        settings.visibleTab(for: appState.selectedTab)
    }

    /// The Meetings tab is on its list, where the meeting being recorded has a card with its own
    /// timer, Panel button and Stop. The strip would be a second set of the same three things.
    private var isShowingLiveCard: Bool {
        activeTab == .meetings && !appState.isShowingSettings && !appState.isSearching
            && meetings.isAvailable && meetings.isShowingHome && !screenRecording.isShowingList
    }

    /// The Meetings tab is on its list, where the screen recording has a card with its own time and
    /// Stop: the strip would say it twice.
    private var isShowingScreenCard: Bool {
        activeTab == .meetings && !appState.isShowingSettings && !appState.isSearching
            && (!meetings.isAvailable || meetings.isShowingHome) && !screenRecording.isShowingList
    }

    private var nextEvent: AgendaEvent? {
        guard settings.isEnabled(.calendar), !appState.isShowingSettings else { return nil }
        return agenda.nextEvent
    }

    @ViewBuilder
    private var content: some View {
        if appState.isShowingSettings {
            SettingsView()
        } else if appState.isSearching {
            SearchResultsView(submissions: searchSubmissions)
        } else {
            switch activeTab {
            case .tasks: TasksView()
            case .notes: NotesView()
            case .links: LinksView()
            case .clipboard: ClipboardView()
            case .agents: AgentsView()
            case .meetings: MeetingsView()
            case .git: GitView()
            case .calendar: AgendaView()
            case .system: SystemView()
            }
        }
    }

    @ViewBuilder
    private var toast: some View {
        if let message = appState.toast {
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                .padding(.bottom, 36)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(message)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Rail

/// The destinations, grouped by purpose, with search, pin and settings at the bottom.
private struct SideRail: View {
    let activeTab: AppTab

    @Environment(AppState.self) private var appState
    @Environment(SettingsStore.self) private var settings
    @Environment(AgentsViewModel.self) private var agents
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { offset, tabs in
                        if offset > 0 {
                            Divider()
                                .frame(width: 28)
                                .opacity(0.6)
                                .padding(.vertical, 5)
                        }
                        ForEach(tabs) { tab in
                            RailButton(
                                tab: tab,
                                // Search and settings replace the screen, so nothing is selected then.
                                isSelected: tab == activeTab && !appState.isShowingSettings && !appState.isSearching,
                                badgeCount: tab == .agents ? agents.attentionCount : 0,
                                shortcut: settings.shortcutNumber(for: tab)
                            ) {
                                appState.select(tab)
                                settings.lastTab = tab
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
            }

            VStack(spacing: 2) {
                IconButton(
                    symbol: "magnifyingglass",
                    help: meetings.isAvailable ? "Search tasks, notes and meetings (⌘F)" : "Search tasks and notes (⌘F)",
                    isActive: appState.isSearching
                ) {
                    appState.beginSearch()
                }
                HStack(spacing: 2) {
                    IconButton(
                        symbol: appState.isPinned ? "pin.fill" : "pin",
                        help: appState.isPinned ? "Unpin (⌘P)" : "Keep open (⌘P)",
                        isActive: appState.isPinned
                    ) {
                        appState.isPinned.toggle()
                    }
                    IconButton(symbol: "gearshape", help: "Settings (⌘,)", isActive: appState.isShowingSettings) {
                        appState.isSearching = false
                        appState.isShowingSettings.toggle()
                    }
                }
            }
            .padding(.bottom, 8)
        }
        .frame(width: Design.railWidth)
        .overlay(alignment: .trailing) {
            // An overlay, so the rule does not take width from the 60 pt.
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Divider().opacity(0.6)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    /// The enabled tabs by group; a group with none shows neither buttons nor a rule.
    private var groups: [[AppTab]] {
        TabGroup.allCases
            .map { group in settings.enabledTabs.filter { $0.group == group } }
            .filter { !$0.isEmpty }
    }
}

private struct RailButton: View {
    let tab: AppTab
    let isSelected: Bool
    let badgeCount: Int
    /// The ⌘ digit that selects this tab, if it has one.
    let shortcut: Int?
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .overlay(alignment: .topTrailing) {
                        if badgeCount > 0 {
                            Circle().fill(Color.orange).frame(width: 6.5, height: 6.5).offset(x: 4, y: -3)
                        }
                    }
                    // A fixed height keeps every caption on one line whatever the symbol's shape.
                    .frame(height: 18)
                Text(tab.title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .frame(width: Design.railWidth, height: 42)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.14)) : AnyShapeStyle(Color.primary.opacity(isHovered ? 0.07 : 0)))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .help(tooltip)
        .accessibilityLabel(tab.title)
        .accessibilityValue(badgeCount > 0 ? "\(badgeCount) waiting for you" : "")
        .accessibilityHint(shortcut.map { "Shortcut ⌘\($0)" } ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var tooltip: String {
        let suffix = shortcut.map { " (⌘\($0))" } ?? ""
        if badgeCount > 0 { return "\(tab.title) — \(badgeCount) waiting for you\(suffix)" }
        return tab.title + suffix
    }
}

// MARK: - Search field

/// Heads the content column while searching; the rail stays where it is.
private struct SearchBar: View {
    /// Return: open the first result.
    let onSubmit: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(MeetingsViewModel.self) private var meetings
    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var appState = appState
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(.secondary)
            TextField(meetings.isAvailable ? "Search tasks, notes and meetings" : "Search tasks and notes", text: $appState.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isFocused)
                .onSubmit(onSubmit)
            Button {
                appState.endSearch()
            } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .help("Close search (Esc)")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .onAppear { isFocused = true }
        .onChange(of: appState.focusRequest) { isFocused = true }
    }
}

// MARK: - Footer

private struct FooterBar: View {
    @Environment(AppState.self) private var appState
    @Environment(SettingsStore.self) private var settings
    @Environment(SystemViewModel.self) private var system
    @Environment(AgentsViewModel.self) private var agents

    var body: some View {
        HStack(spacing: 10) {
            Button {
                if settings.isEnabled(.system) { appState.showSystem() }
            } label: {
                HStack(spacing: 9) {
                    Label(cpuText, systemImage: "cpu")
                    Label(memoryText, systemImage: "memorychip")
                }
                .labelStyle(CompactLabelStyle())
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("CPU and memory in use — open System")

            Spacer(minLength: 4)

            if settings.isEnabled(.agents), !agents.sessions.isEmpty {
                Button {
                    appState.select(.agents)
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(agentSummaryColor).frame(width: 6, height: 6)
                        Text(agentSummary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open Agents")
            }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .padding(.horizontal, Design.gutter)
        .frame(height: 26)
    }

    private var cpuText: String {
        system.snapshot?.cpu.map { Formatting.percent($0.overall) } ?? "—"
    }

    private var memoryText: String {
        guard let memory = system.snapshot?.memory else { return "—" }
        return "\(Formatting.bytes(memory.usedBytes)) / \(Formatting.bytes(memory.totalBytes))"
    }

    private var agentSummary: String {
        let waiting = agents.attentionCount
        let total = agents.sessions.count
        if waiting > 0 { return "\(waiting) agent\(waiting == 1 ? "" : "s") waiting for you" }
        let working = agents.sessions.filter { $0.status == .working }.count
        if working > 0 { return "\(working) of \(total) agent\(total == 1 ? "" : "s") working" }
        return "\(total) agent\(total == 1 ? "" : "s") idle"
    }

    private var agentSummaryColor: Color {
        if agents.attentionCount > 0 { return .orange }
        return agents.sessions.contains { $0.status == .working } ? .blue : .secondary.opacity(0.6)
    }
}

// MARK: - Search

/// Results across every task (at any depth), every note and every meeting.
struct SearchResultsView: View {
    @Environment(AppState.self) private var appState
    @Environment(TasksViewModel.self) private var tasks
    @Environment(NotesViewModel.self) private var notes
    @Environment(MeetingsViewModel.self) private var meetings
    /// How many times Return was pressed in the search field. Each opens the first result.
    var submissions = 0
    /// Meetings whose summary or transcript has the query, found after the person stops typing.
    @State private var meetingContentResults: [SearchResult] = []
    /// Where the query was found in each of those meetings, to open the transcript at that line.
    @State private var meetingMatches: [String: MeetingContentMatch] = [:]

    var body: some View {
        let query = appState.searchQuery.trimmingCharacters(in: .whitespaces)

        Group {
            content(query: query, results: results(for: query))
        }
        // The history is only read while the Meetings tab is open, and a search needs it too.
        .onAppear { meetings.refreshHistory() }
        .task(id: query) {
            guard !query.isEmpty, meetings.isAvailable else {
                meetingContentResults = []
                meetingMatches = [:]
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let history = meetings.history
            let matches = await meetings.contentMatches(for: query, in: history)
            guard !Task.isCancelled else { return }
            meetingMatches = matches
            meetingContentResults = history.compactMap { entry in
                matches[entry.id].map {
                    SearchResult(target: .meeting(id: entry.id), title: entry.meeting.displayTitle, subtitle: $0.line)
                }
            }
        }
        // Return: the first result, as the list shows it.
        .onChange(of: submissions) {
            let query = appState.searchQuery.trimmingCharacters(in: .whitespaces)
            if let first = results(for: query).first { open(first) }
        }
    }

    /// Matches in titles and notes first, then the meetings that only have it in their text.
    private func results(for query: String) -> [SearchResult] {
        var results = Search.run(query: query, tasks: tasks.tasks, notes: notes.notes, meetings: meetings.searchDocuments)
        let known = Set(results.map(\.id))
        results += meetingContentResults.filter { !known.contains($0.id) }
        return Array(results.prefix(40))
    }

    @ViewBuilder
    private func content(query: String, results: [SearchResult]) -> some View {
        if query.isEmpty {
            EmptyStateView(
                symbol: "magnifyingglass",
                title: "Search",
                message: meetings.isAvailable
                    ? "Find any task, subtask, note or meeting by its title or text."
                    : "Find any task, subtask or note by its title or text."
            )
        } else if results.isEmpty {
            EmptyStateView(symbol: "magnifyingglass", title: "No results", message: "Nothing matches “\(query)”.")
        } else {
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(results) { result in
                        row(result)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
        }
    }

    private func row(_ result: SearchResult) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol(for: result))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title)
                    .font(.system(size: 13))
                    .strikethrough(result.isDone)
                    .foregroundStyle(result.isDone ? .secondary : .primary)
                    .lineLimit(1)
                if !result.subtitle.isEmpty {
                    Text(result.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { open(result) }
        .hoverHighlight()
    }

    private func symbol(for result: SearchResult) -> String {
        switch result.target {
        case .task: result.isDone ? "checkmark.circle" : "circle"
        case .note: "note.text"
        case .meeting: "waveform"
        }
    }

    private func open(_ result: SearchResult) {
        switch result.target {
        case .task(let path):
            tasks.navigate(toPath: path)
            appState.select(.tasks)
        case .note(let id):
            notes.open(id)
            appState.select(.notes)
        case .meeting(let id):
            // The line under the row is where the words were found: opening it goes there. A row
            // that shows the meeting's summary instead opens the summary.
            let match = meetingMatches[id].flatMap { $0.line == result.subtitle ? $0 : nil }
            meetings.openMeeting(id, matching: match)
            appState.select(.meetings)
        }
        appState.endSearch()
    }
}
