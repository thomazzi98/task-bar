import SwiftUI
import TaskBarCore

/// What the panel shows before a recording: a title, a preset and a language, and the button that
/// starts it. Everything on it is optional; Return alone starts.
struct ReadyCardView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(SettingsStore.self) private var settings
    @Environment(TextAssistant.self) private var assistant
    @FocusState private var titleIsFocused: Bool
    @State private var titleFieldHeight: CGFloat = 0
    @State private var titleBlockHeight: CGFloat = 0

    /// How much taller the title's block is than its field: the status under it and the gap before it,
    /// or nothing while there is none.
    private func reportTitleStatus() {
        guard titleFieldHeight > 0, titleBlockHeight > 0 else { return }
        panel.readyStatusHeight = max(titleBlockHeight - titleFieldHeight, 0)
    }

    /// Return in the title and the Start button are one path: both wait for the last words of a title
    /// being dictated, and start the meeting once they are in.
    private func start() {
        assistant.afterDictation { meetings.startRecording(from: .panel) }
    }

    var body: some View {
        @Bindable var meetings = meetings
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Ready to record")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                IconButton(symbol: "xmark", help: "Hide (Esc)", action: panel.hide)
            }

            // The card is a window of one fixed height. What dictation or "Tidy up" says under the field
            // makes this block taller than the field, and the window is told by how much so that it
            // grows: nothing else here is measured, because a row that says nothing must stay out of
            // the stack (measuring it would leave a gap in its place).
            VStack(alignment: .leading, spacing: 10) {
                TextField("Meeting title", text: $meetings.draft.title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($titleIsFocused)
                    .voiceInput(
                        targetID: "meeting-ready-title",
                        text: $meetings.draft.title,
                        onSubmit: start
                    )
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .accessibilityLabel("Meeting title")
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        titleFieldHeight = $0
                        reportTitleStatus()
                    }
                VoiceInputStatus(targetID: "meeting-ready-title", text: $meetings.draft.title)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                titleBlockHeight = $0
                reportTitleStatus()
            }

            ContinuationChip()

            HStack(spacing: 5) {
                Text("Preset").font(.system(size: 11.5)).foregroundStyle(.secondary)
                PresetMenu()
                Spacer(minLength: 0)
            }

            LanguageAndModelRow(language: $meetings.draft.language)

            AlsoRecordScreenRow()

            if meetings.showsPreflight {
                PreflightSection(items: meetings.preflightItems, onAction: meetings.perform)
            }

            if let problem = meetings.visibleStartProblem {
                NoticeBanner(text: problem.message)
                if problem.offersPrivacySettings {
                    PillButton(title: "Open Privacy Settings", symbol: "gearshape") {
                        Opener.openSystemSettings(pane: PrivacyPane.microphone)
                    }
                }
            }

            Spacer(minLength: 0)

            // What the recording is waiting for, named, on a line of its own: the step can be long.
            if meetings.phase == .preparing {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                    Text(meetings.preparationStep.text)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(height: MeetingPanelController.preparingStepHeight - 10)
            }

            HStack(spacing: 8) {
                Spacer()
                if meetings.phase == .preparing {
                    PillButton(title: "Cancel", tint: .secondary) { meetings.cancelPreparation() }
                        .help("Stop getting ready and discard this meeting")
                }
                Button {
                    start()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "record.circle").font(.system(size: 12, weight: .semibold))
                        Text("Start recording").font(.system(size: 12, weight: .semibold))
                        Text("↩").font(.system(size: 11, weight: .medium)).opacity(0.7)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.accentColor))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .disabled(!meetings.phase.canStart)
                .opacity(meetings.phase.canStart ? 1 : 0.5)
            }

            Text("Let people know you are transcribing.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(PanelDragRegion())
        // The speech model is a model of one language, so another language is another question.
        .onChange(of: meetings.draft.language) { _, _ in meetings.refreshPreflight() }
    }
}

/// The preset the meeting starts with, chosen from the saved ones. "None" is a valid choice. On the
/// Meetings tab (`offersManage`) the presets themselves can be managed from here too; the panel has
/// no screen to take that to.
struct PresetMenu: View {
    var offersManage = false

    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        Menu {
            Button("None") { meetings.selectPreset(nil) }
            if !meetings.presets.isEmpty { Divider() }
            ForEach(meetings.presets) { preset in
                Button(preset.name.isEmpty ? "Untitled preset" : preset.name) { meetings.selectPreset(preset.id) }
            }
            if offersManage {
                Divider()
                Button("Manage presets…") { meetings.managePresets() }
            }
        } label: {
            HStack(spacing: 3) {
                Text(meetings.selectedPreset.map { $0.name.isEmpty ? "Untitled preset" : $0.name } ?? "None")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
        }
        .plainMenu()
        .accessibilityLabel("Preset")
    }
}

/// What the panel shows once the recording has stopped: the meeting is saved, its summary is written in
/// the background, and the card can be closed whenever the person likes. A new recording may start
/// without waiting for it.
struct DoneCardView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel

    var body: some View {
        let entry = meetings.finishedEntry
        let isWriting = entry.map(meetings.isSummarizing) ?? false
        let problem = entry.flatMap { meetings.summaryFailures[$0.id] }
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(isWriting ? "SAVED · WRITING THE SUMMARY" : "SAVED")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                IconButton(symbol: "xmark", help: "Close", action: meetings.dismissFinished)
            }

            Text(entry?.meeting.displayTitle ?? meetings.liveTitle)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(2)

            if let entry, isWriting {
                SummaryProgressLine(entry: entry)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if let entry, isWriting {
                        let streaming = meetings.streamingSummary(for: entry) ?? ""
                        if !streaming.isEmpty {
                            Text(firstParagraph(of: streaming))
                                .font(.system(size: 13))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else if let preview = entry?.meeting.summary?.preview, !preview.isEmpty {
                        Text(preview)
                            .font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                        if let count = entry?.meeting.summary?.actionItemCount, count > 0 {
                            Text("\(count) action item\(count == 1 ? "" : "s")")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    } else if let problem {
                        NoticeBanner(text: "Saved without a summary: \(problem)")
                    } else if entry?.meeting.transcript.words == 0 {
                        Text("Nothing was transcribed. The meeting is saved with what it recorded, and there is no summary.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("The transcript is saved. There is no summary for this meeting.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 6) {
                PillButton(title: "Open in Meetings", symbol: "waveform", isProminent: true) {
                    meetings.openInMeetings()
                }
                if let entry {
                    // The summary is written in this meeting's own Claude session; a terminal opened on
                    // it now would be a second process on the same conversation.
                    PillButton(title: "Open in Claude Code", symbol: "terminal", tint: .secondary) {
                        meetings.openInClaudeCode(entry)
                    }
                    .disabled(isWriting || meetings.isFinalizing)
                    .opacity(isWriting || meetings.isFinalizing ? 0.5 : 1)
                    .help(isWriting ? "Available once the summary is written" : "Continue this meeting's conversation in Terminal")
                }
                Spacer(minLength: 0)
                PillButton(title: "Close", tint: .secondary, action: meetings.dismissFinished)
            }
        }
        .padding(14)
        .background(PanelDragRegion())
    }

    /// The first paragraph of a summary being written, with its heading left out.
    private func firstParagraph(of markdown: String) -> String {
        MeetingSummaryParser.preview(of: markdown, limit: 400)
    }
}
