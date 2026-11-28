import SwiftUI
import TaskBarCore

/// What the tab shows when nothing is recording: the setup of the next meeting and the button that
/// starts it. Everything on it is optional, so Return in the title alone starts.
struct StartMeetingCard: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(AgendaViewModel.self) private var agenda
    @Environment(AppState.self) private var appState
    @FocusState private var titleIsFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            MeetingSetupForm(isExpanded: meetings.isSetupExpanded, titleIsFocused: $titleIsFocused) {
                meetings.startRecording()
            }

            HStack(spacing: 8) {
                PillButton(
                    title: meetings.isSetupExpanded ? "Hide setup" : "Setup…",
                    symbol: meetings.isSetupExpanded ? "chevron.up" : "slider.horizontal.3",
                    tint: .secondary
                ) {
                    withAnimation(.easeOut(duration: 0.14)) { meetings.setSetupExpanded(!meetings.isSetupExpanded) }
                }
                .help("Other party, context and files for this meeting")
                Spacer(minLength: 4)
                if meetings.phase == .preparing {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                    Text("Getting ready…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    PillButton(title: "Cancel", tint: .secondary) { meetings.cancelPreparation() }
                        .help("Stop getting ready and discard this meeting")
                }
                PillButton(title: "Start recording", symbol: "record.circle", isProminent: true) {
                    meetings.startRecording()
                }
                .disabled(!meetings.phase.canStart)
                .opacity(meetings.phase.canStart ? 1 : 0.5)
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
        .meetingCard()
        .onAppear {
            useEventInProgress()
            meetings.prepareDraft()
            // ⌘N from another screen of the tab arrives here after the field exists.
            if meetings.library.takeTitleFocusRequest() { titleIsFocused = true }
        }
        .onChange(of: appState.focusRequest) {
            _ = meetings.library.takeTitleFocusRequest()
            titleIsFocused = true
        }
    }

    /// The meeting of the calendar that is on right now names the recording, unless the user has
    /// already typed a title of their own. A title the app made up ("Meeting · Fri 27 Nov 14:30")
    /// is not theirs: it is made again, so it never shows yesterday's time.
    private func useEventInProgress() {
        // A continuation's title was made from the earlier meeting's, not from the clock.
        if meetings.draft.continuesFrom == nil, meetings.draft.title.hasPrefix("Meeting · ") {
            meetings.draft.title = ""
            meetings.draft.calendarEvent = nil
        }
        guard meetings.draft.title.isEmpty, let event = agenda.nextEvent, event.isInProgress(at: Date()) else { return }
        meetings.prefillDraft(from: MeetingCalendarEvent(id: event.id, title: event.title, start: event.start, end: event.end))
    }
}
