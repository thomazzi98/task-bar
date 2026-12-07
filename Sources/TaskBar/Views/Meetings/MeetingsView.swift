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
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        if !meetings.isAvailable {
            unavailable
                .animation(.easeOut(duration: 0.16), value: screenRecording.isShowingList)
        } else {
            screen
                .animation(.easeOut(duration: 0.16), value: screenID)
                .onAppear { meetings.refreshHistory() }
                .onChange(of: meetings.phase) { old, new in openFinishedMeeting(from: old, to: new) }
        }
    }

    /// Meetings need macOS 26, but the screen recorder only needs 15: on a Mac in between the tab
    /// holds its controls above the message, and its list when that is open.
    @ViewBuilder
    private var unavailable: some View {
        if screenRecording.isShowingList {
            ScreenRecordingsView()
                .transition(.move(edge: .trailing).combined(with: .opacity))
        } else {
            VStack(spacing: 0) {
                if screenRecording.isAvailable {
                    ScreenRecordingCard()
                        .padding(.horizontal, Design.gutter)
                        .padding(.top, 10)
                }
                EmptyStateView(
                    symbol: "waveform",
                    title: "Meetings need macOS 26",
                    message: "Transcribing on this Mac uses the speech engine that ships with macOS 26."
                )
            }
            .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var screen: some View {
        if screenRecording.isShowingList {
            ScreenRecordingsView()
                .transition(.move(edge: .trailing).combined(with: .opacity))
        } else if meetings.isShowingPresets {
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
        if screenRecording.isShowingList { return "recordings" }
        if meetings.isShowingPresets { return "presets" }
        if meetings.isShowingLiveDetail { return "live" }
        return meetings.selectedMeetingID ?? "home"
    }

    /// A meeting that is stopped while this tab is on screen opens, and its summary appears in it as
    /// it is written. On any other tab the menu bar icon's green dot says the summary is ready.
    private func openFinishedMeeting(from old: MeetingPhase, to new: MeetingPhase) {
        guard new == .done, old == .recording || old == .paused,
              let entry = meetings.finishedEntry
        else { return }
        meetings.refreshHistory()
        meetings.selectMeeting(entry.id)
    }
}

/// The list screen: the card for what is happening now, search, and the past meetings by day.
private struct MeetingsHomeView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(ScreenRecordingViewModel.self) private var screenRecording
    @State private var query = ""
    @State private var submissions = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                card
                if screenRecording.isAvailable { ScreenRecordingCard() }
                if !pastMeetings.isEmpty {
                    MeetingSearchField(query: $query) { submissions += 1 }
                }
                MeetingListView(entries: pastMeetings, pinned: meetings.recoveredEntries, query: query, submissions: submissions)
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

    /// Lets only web links in this view's text open, and a `[12:34]` link jump to that moment of the
    /// transcript. The meeting views show what a model wrote from audio, screenshots and files that
    /// other people control, and a link in it must not be able to launch `file:` or another app's
    /// scheme. The other tabs keep the system's behaviour.
    func opensOnlyWebLinks() -> some View {
        modifier(WebLinksOnly())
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
    /// Return: open the first result.
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            TextField("Search meetings", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .onSubmit(onSubmit)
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

/// What a click on a `[12:34]` in a summary or an answer does: take the person to the transcript at
/// that time. Set by the screen that has a transcript to take them to.
private struct JumpToTranscriptKey: EnvironmentKey {
    static let defaultValue: (@MainActor (TimeInterval) -> Void)? = nil
}

extension EnvironmentValues {
    var jumpToTranscript: (@MainActor (TimeInterval) -> Void)? {
        get { self[JumpToTranscriptKey.self] }
        set { self[JumpToTranscriptKey.self] = newValue }
    }
}

private struct WebLinksOnly: ViewModifier {
    @Environment(\.jumpToTranscript) private var jump

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            if let seconds = MeetingTimecode.seconds(of: url) {
                MainActor.assumeIsolated { jump?(seconds) }
                return .handled
            }
            return MeetingLinkPolicy.allowsOpening(url) ? .systemAction : .discarded
        })
    }
}
