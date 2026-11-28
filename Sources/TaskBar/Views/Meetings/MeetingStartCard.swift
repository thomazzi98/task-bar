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
                    PillButton(title: "Cancel", tint: .secondary) { meetings.cancelPreparation() }
                        .help("Stop getting ready and discard this meeting")
                }
                PillButton(title: "Start recording", symbol: "record.circle", isProminent: true) {
                    meetings.startRecording()
                }
                .disabled(!meetings.phase.canStart)
                .opacity(meetings.phase.canStart ? 1 : 0.5)
            }

            // What the recording is waiting for, named: the step can be a model downloading.
            if meetings.phase == .preparing {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                    Text(meetings.preparationStep.text)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // The one thing that stops a recording, with its button, before anyone presses Start.
            if let item = meetings.blockingPreflightItem {
                PreflightRow(item: item, onAction: meetings.perform)
            }
            if let problem = meetings.visibleStartProblem {
                NoticeBanner(text: problem.message)
                if problem.offersPrivacySettings {
                    PillButton(title: "Open Privacy Settings", symbol: "gearshape") {
                        Opener.openSystemSettings(pane: "com.apple.preference.security?Privacy_Microphone")
                    }
                }
            }
            Text("Let people know you are transcribing.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .meetingCard()
        .onAppear {
            meetings.prepareDraft()
            meetings.refreshPreflight()
            // ⌘N from another screen of the tab arrives here after the field exists.
            if meetings.library.takeTitleFocusRequest() { titleIsFocused = true }
        }
        .onChange(of: appState.focusRequest) {
            _ = meetings.library.takeTitleFocusRequest()
            titleIsFocused = true
        }
    }
}
