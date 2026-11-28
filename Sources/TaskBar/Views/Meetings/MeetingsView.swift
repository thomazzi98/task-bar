import SwiftUI
import TaskBarCore

/// The Meetings tab: the library and control room. It starts and watches a recording, lists what
/// was recorded, and opens a meeting into its summary, transcript and questions.
///
/// One screen at a time, like the other tabs: the list with the start card, a meeting's detail, the
/// live meeting's own screen, or the presets. Escape steps back one level (`stepBack` on the view
/// model, wired in `AppEnvironment`).
struct MeetingsView: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        if !meetings.isAvailable {
            EmptyStateView(
                symbol: "waveform",
                title: "Meetings need macOS 26",
                message: "Transcribing on this Mac uses the speech engine that ships with macOS 26."
            )
        } else {
            screen
                .animation(.easeOut(duration: 0.16), value: screenID)
                .onAppear { meetings.refreshHistory() }
                .onChange(of: meetings.phase) { old, new in openFinishedMeeting(from: old, to: new) }
        }
    }

    @ViewBuilder
    private var screen: some View {
        if meetings.isShowingPresets {
            MeetingPresetsView()
                .transition(.move(edge: .trailing).combined(with: .opacity))
        } else if meetings.isShowingLiveDetail {
            LiveMeetingDetailView()
                .transition(.move(edge: .trailing).combined(with: .opacity))
        } else if let entry = meetings.selectedMeeting {
            MeetingDetailView(entry: entry)
                .id(entry.id)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        } else {
            MeetingsHomeView()
                .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    /// Changes whenever another screen takes the place of the current one.
    private var screenID: String {
        if meetings.isShowingPresets { return "presets" }
        if meetings.isShowingLiveDetail { return "live" }
        return meetings.selectedMeetingID ?? "home"
    }

    /// A meeting that finishes while this tab is on screen opens, so the summary the user waited for
    /// is in front of them. On any other tab the menu bar icon's green dot says it is ready.
    private func openFinishedMeeting(from old: MeetingPhase, to new: MeetingPhase) {
        guard new == .done, old == .summarizing || old == .recording || old == .paused,
              let entry = meetings.finishedEntry
        else { return }
        meetings.refreshHistory()
        meetings.selectMeeting(entry.id)
    }
}

/// The list screen: the card for what is happening now, search, and the past meetings by day.
private struct MeetingsHomeView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                card
                if !pastMeetings.isEmpty {
                    MeetingSearchField(query: $query)
                }
                MeetingListView(entries: pastMeetings, query: query)
            }
            .padding(.horizontal, Design.gutter)
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
    }

    /// The meeting being recorded is the live card's business, not a row of the history.
    private var pastMeetings: [MeetingEntry] {
        meetings.history.filter { $0.meeting.state != .recording }
    }

    @ViewBuilder
    private var card: some View {
        switch meetings.phase {
        case .recording, .paused:
            LiveMeetingCard()
        case .summarizing:
            SummarizingCard()
        case .idle, .preparing, .done:
            StartMeetingCard()
        }
    }
}

// MARK: - Shared look

extension View {
    /// The tinted rounded block the tab's cards sit in.
    func meetingCard() -> some View {
        padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    /// Lets only web links in this view's text open. The meeting views show what a model wrote from
    /// audio, screenshots and files that other people control, and a link in it must not be able to
    /// launch `file:` or another app's scheme. The other tabs keep the system's behaviour.
    func opensOnlyWebLinks() -> some View {
        environment(\.openURL, OpenURLAction { url in
            MeetingLinkPolicy.allowsOpening(url) ? .systemAction : .discarded
        })
    }

    /// The recessed box a text field sits in.
    func meetingFieldBox() -> some View {
        padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}

/// The search field of the history, in the style of the Clipboard tab's.
private struct MeetingSearchField: View {
    @Binding var query: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            TextField("Search meetings", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
    }
}
