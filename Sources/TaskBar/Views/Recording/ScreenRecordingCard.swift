import SwiftUI
import TaskBarCore

/// The screen recorder's control on the Meetings tab: how to start, a way to the recordings, what
/// is being recorded and a Stop, and what the last recording came to.
///
/// It is the same control whether or not meetings work on this Mac: on macOS 15 to 25 it sits above
/// the message that meetings need macOS 26.
struct ScreenRecordingCard: View {
    @Environment(ScreenRecordingViewModel.self) private var screenRecording
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            switch screenRecording.phase {
            case .recording, .paused, .finishing:
                running
            case .countingDown:
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "timer").font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
                        Text(RecordingCountdown.title(remaining: screenRecording.countdownRemaining ?? 0))
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        Spacer(minLength: 4)
                        PillButton(title: "Cancel", tint: .secondary) { screenRecording.stop() }
                            .help(RecordingCountdown.cardCancelHelp)
                    }
                    Text(RecordingCountdown.hint).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            case .starting:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                    Text("Starting the recording…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    // A start can wait on a permission prompt, so it can be given up.
                    PillButton(title: "Cancel", tint: .secondary) { screenRecording.stop() }
                        .help("Give up starting the recording")
                }
            case .idle, .choosing:
                idle
            }
            if let outcome = screenRecording.lastOutcome, !screenRecording.phase.isBusy {
                ScreenRecordingOutcomeView(outcome: outcome)
            }
        }
        .meetingCard()
    }

    // MARK: Idle

    private var idle: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: "display")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ScreenRecordingLabels.cardTitle).font(.system(size: 13, weight: .semibold))
                    Text(ScreenRecordingLabels.cardDetail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                PillButton(title: "Record screen…", symbol: "record.circle", tint: .accentColor) {
                    screenRecording.showPicker()
                }
                .help(startHelp)
            }
            Button {
                screenRecording.showList()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "film.stack").font(.system(size: 11))
                    Text("Screen recordings").font(.system(size: 11.5, weight: .medium))
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("The recordings in the recordings folder and in meetings, newest first")
            .accessibilityHint("Opens the list of screen recordings")
        }
    }

    private var startHelp: String {
        "Choose a display, a window or an area to record" + (settings.screenRecordingShortcut.map { " (\($0.display))" } ?? "")
    }

    // MARK: Recording

    private var running: some View {
        let isFinishing = screenRecording.phase == .finishing
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: screenRecording.isPaused ? "pause.circle" : "record.circle")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                Text(screenRecording.stripTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if isFinishing {
                    ScreenRecordingFinishingIndicator()
                } else {
                    ScreenRecordingTimer(font: .system(size: 12, weight: .semibold).monospacedDigit())
                }
                Spacer()
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(screenRecording.subject)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                Spacer(minLength: 4)
                ScreenRecordingPauseButton()
                PillButton(title: "Stop", symbol: "stop.fill", tint: .secondary) { screenRecording.stop() }
                    .disabled(isFinishing)
                    .opacity(isFinishing ? 0.5 : 1)
                    .help(ScreenRecordingLabels.stopIconHelp)
            }
            if screenRecording.belongsToMeeting {
                Text("Saved with the meeting, and it stops when the meeting does.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The recorded time. It counts once a second while the recording is written and stands still
/// while it is paused, with nothing scheduled to redraw it: a paused recording has nothing to count.
struct ScreenRecordingTimer: View {
    let font: Font
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        if screenRecording.isPaused {
            Text(screenRecording.timerText()).font(font)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(screenRecording.timerText()).font(font)
            }
        }
    }
}

/// Pause while the recording is written, Resume while it is paused. Not there when there is
/// nothing to pause (the file is being finished). A recording that belongs to a meeting is a separate
/// thing from it, which the tooltip says.
struct ScreenRecordingPauseButton: View {
    /// Only the symbol, for the strip, which has no room for words.
    var isCompact = false
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        let phase = screenRecording.phase
        if phase.isRunning {
            let help = ScreenRecordingLabels.pauseButtonHelp(for: phase, belongsToMeeting: screenRecording.belongsToMeeting)
            let title = phase == .paused ? "Resume" : "Pause"
            let symbol = phase == .paused ? "play.fill" : "pause.fill"
            if isCompact {
                IconButton(symbol: symbol, help: help) { screenRecording.togglePause() }
            } else {
                PillButton(title: title, symbol: symbol, tint: .secondary) { screenRecording.togglePause() }
                    .help(help)
                    .accessibilityHint(help)
            }
        }
    }
}

/// What shows while the file is being finished: how far it has got, when the recorder knows, and a
/// spinner when it does not. Asked twice a second, and only while the file is being finished.
struct ScreenRecordingFinishingIndicator: View {
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            if let progress = screenRecording.finishingProgress {
                ProgressView(value: min(max(progress, 0), 1))
                    .progressViewStyle(.linear)
                    .frame(width: 56)
                    .accessibilityLabel("Finishing the recording")
                    .accessibilityValue(Formatting.percent(progress))
            } else {
                ProgressView().controlSize(.small).scaleEffect(0.7)
            }
        }
    }
}

/// What the last recording came to: that it was saved, and anything that is not what was asked for.
struct ScreenRecordingOutcomeView: View {
    let outcome: ScreenRecordingOutcome
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: outcome.savedNothing ? "xmark.circle" : outcome.isLeftForRecovery ? "clock" : "checkmark.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Text(headline)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if outcome.file != nil {
                    PillButton(title: "Show", symbol: "folder", tint: .secondary) { screenRecording.revealLast() }
                }
                IconButton(symbol: "xmark", help: "Dismiss") { screenRecording.dismissOutcome() }
            }
            if !outcome.notices.isEmpty {
                NoticeBanner(text: outcome.notices.joined(separator: " "), symbol: "info.circle", tint: .secondary)
            }
            // What the person did, not a warning: the file is shorter than the time it took.
            if let pauses = outcome.pauseSentence {
                Text(pauses)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var headline: String {
        // Not a failure: the file is on the disk and is finished at the next launch.
        if outcome.isLeftForRecovery { return "Will be finished when TaskBar next starts" }
        guard let file = outcome.file else { return "Nothing was saved" }
        let length = MeetingHistory.duration(outcome.duration).map { " · \($0)" } ?? ""
        return "Saved \(file.deletingPathExtension().lastPathComponent)\(length)"
    }
}

/// Why a recording could not start, above whatever tab is open, so it is seen wherever the person is
/// when the shortcut is pressed.
struct ScreenRecordingProblemBanner: View {
    let problem: ScreenRecordingProblem
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            NoticeBanner(text: problem.message, onDismiss: { screenRecording.dismissProblem() })
            if problem.offersPrivacySettings {
                PillButton(title: "Open Privacy Settings", symbol: "gearshape") {
                    Opener.openSystemSettings(pane: PrivacyPane.screenRecording)
                }
            }
        }
        .padding(.horizontal, Design.gutter)
        .padding(.vertical, 7)
        .accessibilityElement(children: .contain)
    }
}

/// The strip at the top of every tab while the screen is being recorded and no meeting is, so the
/// recording is never out of sight: `Recording the screen · Built-in Display · 2:14   [Stop]`.
struct ScreenRecordingStrip: View {
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        let isFinishing = screenRecording.phase == .finishing
        HStack(spacing: 7) {
            Image(systemName: screenRecording.isPaused ? "pause.circle" : "record.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
            Text(screenRecording.stripTitle)
                .font(.system(size: 12, weight: .semibold))
            Text("·").foregroundStyle(.tertiary)
            Text(screenRecording.subject)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)
            if isFinishing {
                ScreenRecordingFinishingIndicator()
            } else {
                ScreenRecordingTimer(font: .system(size: 12, weight: .semibold).monospacedDigit())
                    .fixedSize()
            }
            Spacer(minLength: 6)
            ScreenRecordingPauseButton(isCompact: true)
            PillButton(title: "Stop", symbol: "stop.fill", tint: .secondary) { screenRecording.stop() }
                .disabled(isFinishing)
                .opacity(isFinishing ? 0.5 : 1)
                .help(ScreenRecordingLabels.stopIconHelp)
        }
        .padding(.horizontal, Design.gutter)
        .frame(height: 34)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The screen is being recorded")
    }
}
