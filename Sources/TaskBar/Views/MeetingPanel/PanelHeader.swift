import SwiftUI
import TaskBarCore

/// The strip at the top of the panel: whether it is recording and for how long, what the meeting is
/// called, the two meters and the few controls that are not worth a row of their own.
struct PanelHeader: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        HStack(spacing: 5) {
            RecordingIndicator()
                .fixedSize()
            PanelStateWords()

            Text(meetings.liveTitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)

            LanguageSwitch()
            MeterPair().fixedSize()
            ExposureChip()
            RemoteViewChip()
            PanelMenu()
            PanelIconButton(symbol: "rectangle.compress.vertical", help: "Compact mode", action: panel.toggleCompact)
            PanelIconButton(symbol: "xmark", help: PanelHint.hide(shortcut: settings.meetingPanelShortcut?.display), action: panel.hide)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(PanelDragRegion())
    }
}

/// A header button narrower than the popover's, because the panel's header has to fit a title.
struct PanelIconButton: View {
    let symbol: String
    let help: String
    var width: CGFloat = 22
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: width, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(isHovered ? 0.07 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The recording dot and the time. While paused it says so in words, so the state is never carried
/// by colour alone.
struct RecordingIndicator: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        let isPaused = meetings.phase == .paused
        HStack(spacing: 5) {
            Circle()
                .fill(isPaused ? Color.orange : Color.red)
                .frame(width: 8, height: 8)
            if isPaused {
                Text("Paused")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Design.amberText)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(meetings.timerText(at: context.date))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isPaused ? "Paused" : "Recording")
        .help(isPaused ? "Paused" : "Recording")
    }
}

/// The microphone and the Mac's audio, side by side, each with a small glyph so it is plain which
/// is which. The second turns amber once the microphone has spoken and a minute of the Mac's audio
/// has arrived with nothing in it, which is almost always a permission (a quiet Mac delivers no
/// audio at all, and is not counted); the first shows a slashed microphone while that side is not
/// being transcribed.
struct MeterPair: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        let levels = meetings.levels
        let isMuted = meetings.isMicrophoneMuted
        let isSilent = meetings.otherSide == .silent
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                Image(systemName: isMuted ? "mic.slash" : "mic")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isMuted ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                LevelMeterView(level: isMuted ? 0 : levels.me, label: "Microphone level")
            }
            .help(MeetingLabels.microphoneMeterHelp(isOff: isMuted, screenRecordingRuns: screenRecording.phase.showsStopControl))
            HStack(spacing: 2) {
                Image(systemName: "speaker.wave.2")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isSilent ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                LevelMeterView(level: levels.them, isWarning: isSilent, label: "Mac audio level")
            }
            .help(isSilent ? "Nothing is coming from this Mac's audio" : "This Mac's audio, which carries the other side")
        }
        .accessibilityElement(children: .contain)
    }
}

/// What sharing the screen would show. A tooltip carries the detail and a click opens the card
/// with the share check; the colour only reinforces what the words say.
struct ExposureChip: View {
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(SettingsStore.self) private var settings

    private var tooltip: String {
        panel.exposure.tooltip(hideShortcut: settings.meetingPanelShortcut?.display)
    }

    var body: some View {
        let exposure = panel.exposure
        Button {
            panel.toggleExposureDetails()
        } label: {
            // Grey whatever it says: the one-time line is what warns, and a glyph that is always
            // amber teaches people to stop seeing it. The tooltip carries the wording.
            Image(systemName: exposure.tone == .amber ? "exclamationmark.triangle" : "display")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(exposure.text). \(tooltip) Click to check what a full-screen share shows.")
        .accessibilityLabel(exposure.text)
        .accessibilityHint("\(tooltip) Opens a check of what a full-screen share shows.")
    }
}

/// The `…` menu: what the row of buttons has no room for.
struct PanelMenu: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(SettingsStore.self) private var settings
    @Environment(ScreenRecordingViewModel.self) private var screenRecording
    @Environment(MeetingRemoteViewModel.self) private var remote

    var body: some View {
        @Bindable var settings = settings
        Menu {
            Text(panel.exposure.text)
            Button("Check what a full-screen share shows…") { panel.showExposureDetails() }
            Button("Show answers on another device…") { panel.showRemoteDetails() }
                .disabled(!remote.isAvailable && !remote.isOn)
            Divider()
            Button(meetings.phase == .paused ? "Resume" : "Pause") { meetings.togglePause() }
            Button(MeetingLabels.microphoneTranscription(isOff: meetings.isMicrophoneMuted)) { meetings.toggleMicrophoneMute() }
            Button("Question…" + (settings.askShortcut.map { " (\($0.display))" } ?? "")) { meetings.focusAsk() }
                .disabled(meetings.assistantUnavailableReason != nil)
            Button(MeetingLabels.catchUpOnTheWholeMeeting) { meetings.run(.recap(minutes: nil)) }
                .disabled(meetings.assistantUnavailableReason != nil)
            // For this meeting only; Settings has the one new meetings start with. It says what it
            // costs, since nothing on the panel does while it is on.
            Toggle(
                MeetingLabels.answerQuestionsAutomatically,
                isOn: Binding(get: { meetings.answersAutomatically }, set: { _ in meetings.toggleAnswersAutomatically() })
            )
            .help(MeetingLabels.answerQuestionsAutomaticallyHelp)
            .disabled(meetings.session?.hasAssistant != true)
            Button("Move to other display") { panel.moveToOtherDisplay() }
                .disabled(!panel.canMoveToOtherDisplay)
            if screenRecording.isAvailable { screenRecordingItem }
            Divider()
            Menu("Live model") {
                MeetingModelMenuItems(
                    selection: meetings.liveModel,
                    onSelect: { meetings.switchModel(to: $0) },
                    onOther: { panel.chooseModelName() }
                )
            }
            .disabled(meetings.session?.hasAssistant != true)
            Menu("Text size") {
                Picker("Text size", selection: $settings.panelTextSize) {
                    ForEach(PanelTextSize.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            }
            Divider()
            // A pick from the menu is a deliberate act, so it asks nothing more.
            Button(MeetingLabels.stop(summarizes: settings.summarizesOnStop)) { meetings.stopRecording() }
                .disabled(meetings.isStopping)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 24)
                .contentShape(Rectangle())
        }
        .plainMenu()
        .help("More")
        .accessibilityLabel("More")
    }

    /// "Record the Screen…", Stop while one runs, or Cancel while one starts. It goes to the picker
    /// like every other way in: what to record is chosen there.
    @ViewBuilder
    private var screenRecordingItem: some View {
        let item = ScreenRecordingLabels.panelItem(for: screenRecording.phase)
        Button(item.title) { screenRecording.toggle() }
            .disabled(!item.isEnabled)
        if let pause = ScreenRecordingLabels.pauseMenuItem(for: screenRecording.phase) {
            Button(pause) { screenRecording.togglePause() }
                .help(ScreenRecordingLabels.pauseButtonHelp(for: screenRecording.phase, belongsToMeeting: screenRecording.belongsToMeeting))
        }
    }
}
