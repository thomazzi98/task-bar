import SwiftUI
import TaskBarCore

/// The Meetings tab, in the small form that makes recording usable end to end: a start card, a card
/// for the meeting in progress, and the past meetings. The full library, detail screens, setup form
/// and presets build on `MeetingsViewModel` in place of this file.
struct MeetingsView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(AppState.self) private var appState

    var body: some View {
        if !meetings.isAvailable {
            EmptyStateView(
                symbol: "waveform",
                title: "Meetings need macOS 26",
                message: "Transcribing on this Mac uses the speech engine that ships with macOS 26."
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    card
                    pastMeetings
                }
                .padding(.horizontal, Design.gutter)
                .padding(.vertical, 10)
            }
            .onAppear { meetings.refreshHistory() }
        }
    }

    // MARK: Card

    @ViewBuilder
    private var card: some View {
        switch meetings.phase {
        case .recording, .paused:
            LiveMeetingCard()
        case .summarizing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(meetings.liveTitle).font(.system(size: 13, weight: .semibold))
                    Text("Summarizing…").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
        case .idle, .preparing, .done:
            StartMeetingCard()
        }
    }

    // MARK: History

    @ViewBuilder
    private var pastMeetings: some View {
        if meetings.history.isEmpty {
            if meetings.phase.canStart {
                Text("Record any call. TaskBar transcribes your microphone and this Mac's audio on this Mac, and Claude helps while you talk.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
            }
        } else {
            SectionBlock(title: "Past meetings") {
                VStack(spacing: 1) {
                    ForEach(meetings.history) { entry in
                        MeetingRow(entry: entry)
                    }
                }
            }
        }
    }
}

/// Title, language and the button that starts a recording.
private struct StartMeetingCard: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(AppState.self) private var appState
    @FocusState private var titleIsFocused: Bool

    var body: some View {
        @Bindable var meetings = meetings
        VStack(alignment: .leading, spacing: 9) {
            TextField("Meeting title", text: $meetings.draft.title)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($titleIsFocused)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                .onSubmit { meetings.startRecording() }
                .onChange(of: appState.focusRequest) { titleIsFocused = true }

            HStack {
                Text("Language").font(.system(size: 11.5)).foregroundStyle(.secondary)
                SegmentedControl(
                    options: MeetingLanguage.allCases.map { (value: $0, label: $0.shortLabel) },
                    selection: $meetings.draft.language
                )
                Spacer()
                PillButton(title: "Start recording", symbol: "record.circle", isProminent: true) {
                    meetings.startRecording()
                }
                .disabled(!meetings.phase.canStart)
                .opacity(meetings.phase.canStart ? 1 : 0.5)
            }

            if meetings.phase == .preparing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                    Text("Getting ready…").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            if let problem = meetings.startProblem {
                NoticeBanner(text: problem.message)
                if problem.offersPrivacySettings {
                    PillButton(title: "Open Privacy Settings", symbol: "gearshape") {
                        Opener.openSystemSettings(pane: "com.apple.preference.security?Privacy_Microphone")
                    }
                }
            }
            if meetings.phase == .done, let problem = meetings.summaryProblem {
                NoticeBanner(text: "The last meeting was saved without a summary: \(problem)")
            }
            Text("Let people know you are transcribing.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
        .onAppear { meetings.prepareDraft() }
    }
}

/// The meeting in progress: its title and time, and the controls the strip also offers.
private struct LiveMeetingCard: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        let isPaused = meetings.phase == .paused
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Circle().fill(isPaused ? Color.orange : Color.red).frame(width: 8, height: 8)
                Text(isPaused ? "Paused" : "Recording")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isPaused ? .orange : .secondary)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(meetings.timerText(at: context.date))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                Spacer()
                HStack(spacing: 5) { MeterPair() }.fixedSize()
            }
            Text(meetings.liveTitle)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(2)
            HStack(spacing: 6) {
                PillButton(title: "Show panel", symbol: "rectangle.on.rectangle", isProminent: true) {
                    meetings.openPanel()
                }
                PillButton(title: isPaused ? "Resume" : "Pause", symbol: isPaused ? "play.fill" : "pause.fill", tint: .secondary) {
                    meetings.togglePause()
                }
                Spacer(minLength: 0)
                ConfirmButton(
                    symbol: "stop.fill",
                    confirmTitle: "Stop and summarize",
                    help: "Stop recording",
                    look: .pill(title: "Stop")
                ) {
                    meetings.stopRecording()
                }
                .disabled(meetings.isStopping)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

/// One past meeting: its title, when it started and how long it ran. A click opens its folder.
private struct MeetingRow: View {
    let entry: MeetingEntry
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        Button {
            meetings.revealInFinder(entry)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.meeting.displayTitle)
                        .font(.system(size: 13))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "folder")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverHighlight()
        .help("Show in Finder")
        .accessibilityLabel("\(entry.meeting.displayTitle), \(subtitle). Show in Finder")
    }

    private static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if seconds < 60 { return "\(Int(seconds)) s" }
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    private var subtitle: String {
        var parts = [entry.meeting.startedAt.formatted(date: .abbreviated, time: .shortened)]
        let seconds = entry.meeting.transcript.durationSeconds
        if seconds >= 1 { parts.append(Self.durationText(seconds)) }
        switch entry.meeting.state {
        case .interrupted: parts.append("interrupted")
        case .recording: parts.append("not finished")
        default: break
        }
        return parts.joined(separator: " · ")
    }
}
