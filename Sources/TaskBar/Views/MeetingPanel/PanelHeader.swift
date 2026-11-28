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

            Text(meetings.liveTitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)

            Button {
                meetings.switchLanguage()
            } label: {
                Chip(text: meetings.language.shortLabel)
            }
            .buttonStyle(.plain)
            .help("Switch the language the meeting is transcribed in (now \(meetings.language.displayName))")
            .accessibilityLabel("Language \(meetings.language.displayName). Switch")

            HStack(spacing: 5) {
                MeterPair()
            }
            .fixedSize()

            ExposureChip()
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
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 24)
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
                    .foregroundStyle(.orange)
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

/// The microphone and the Mac's audio, side by side. The second turns amber when nothing has been
/// heard from the Mac, which is almost always a permission or a muted output.
struct MeterPair: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        let levels = meetings.levels
        LevelMeterView(level: meetings.isMicrophoneMuted ? 0 : levels.me, label: "Microphone level")
            .help(meetings.isMicrophoneMuted ? "Microphone muted" : "Your microphone")
        LevelMeterView(level: levels.them, isWarning: !meetings.hearsOtherSide, label: "Mac audio level")
            .help(meetings.hearsOtherSide ? "The Mac's audio, which carries the other side" : "Nothing heard from the Mac's audio yet")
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
            panel.isShowingExposureDetails.toggle()
        } label: {
            Image(systemName: exposure.tone == .amber ? "exclamationmark.triangle.fill" : "display")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(exposure.tone == .amber ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                .frame(width: 18, height: 22)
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

    var body: some View {
        @Bindable var settings = settings
        Menu {
            Text(panel.exposure.text)
            Button("Check what a full-screen share shows…") { panel.isShowingExposureDetails = true }
            Divider()
            Button(meetings.phase == .paused ? "Resume" : "Pause") { meetings.togglePause() }
            Button(meetings.isMicrophoneMuted ? "Unmute microphone" : "Mute microphone") { meetings.toggleMicrophoneMute() }
            Button("Move to other display") { panel.moveToOtherDisplay() }
                .disabled(!panel.canMoveToOtherDisplay)
            Divider()
            Menu("Live model") {
                MeetingModelMenuItems(
                    selection: meetings.liveModel,
                    onSelect: { meetings.switchModel(to: $0) },
                    onOther: { panel.isChoosingModelName = true }
                )
            }
            .disabled(meetings.session?.hasAssistant != true)
            Divider()
            Menu("Text size") {
                Picker("Text size", selection: $settings.panelTextSize) {
                    ForEach(PanelTextSize.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            }
            Menu("Opacity") {
                Picker("Opacity", selection: $settings.panelOpacity) {
                    ForEach(PanelOpacity.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 24)
                .contentShape(Rectangle())
        }
        .plainMenu()
        .help("More")
        .accessibilityLabel("More")
    }
}
