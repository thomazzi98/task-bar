import SwiftUI
import TaskBarCore

/// The two languages as two segments, `PT | EN`: both are visible, so the current one is read and
/// the other is one click away. It changes only once the recorder has the new language.
struct LanguageSwitch: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        HStack(spacing: 1) {
            ForEach(MeetingLanguage.allCases, id: \.self) { language in
                let isOn = language == meetings.language
                Button {
                    meetings.setLanguage(language)
                } label: {
                    Text(language.shortLabel)
                        .font(.system(size: 10.5, weight: isOn ? .semibold : .regular))
                        .foregroundStyle(isOn ? .primary : .secondary)
                        .frame(width: 22, height: 19)
                        .background(
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .fill(Color.primary.opacity(isOn ? 0.13 : 0))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isOn ? "The meeting is transcribed in \(language.displayName)" : "Transcribe in \(language.displayName)")
                .accessibilityLabel(language.displayName)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(1.5)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
        .opacity(meetings.isSwitchingLanguage ? 0.55 : 1)
        .fixedSize()
    }
}

/// One of the four keys worth pressing during a call: its name, with the letter of its shortcut on a
/// small cap beside it. Every meeting key shares its modifiers, so the tooltip has the whole
/// combination and the one-time line on the panel names the modifiers once.
struct MeetingKeyButton: View {
    enum Style { case bar, compact }

    let shortcut: MeetingShortcut
    let action: MeetingAction
    let help: String
    var style = Style.bar
    var showsCue = false
    var showsCap = true
    /// The assistant answers by itself in this meeting: the key says so, quietly, since nothing
    /// else on the panel would tell the person it is spending their usage.
    var showsAuto = false

    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        let combo = settings.shortcut(for: shortcut)
        let automatic = showsAuto ? ". Answering by itself when the other side asks a question." : ""
        let tooltip = meetings.assistantUnavailableReason ?? "\(action.title): \(help)" + (combo.map { " (\($0.display))" } ?? "") + automatic
        let isBar = style == .bar
        Button {
            meetings.run(action)
        } label: {
            HStack(spacing: isBar ? 5 : 3) {
                if showsCap { KeyCap(label: combo?.keyLabel ?? shortcut.defaultCombo?.keyLabel ?? "", isSmall: !isBar) }
                Text(action.title)
                    .font(.system(size: isBar ? 11.5 : 10.5, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(isBar ? 0.85 : 1)
                if showsAuto {
                    Text("auto")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if showsCue {
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: isBar ? .infinity : nil)
            .padding(.horizontal, isBar ? 0 : 4)
            .padding(.vertical, isBar ? 5 : 4)
            .background(RoundedRectangle(cornerRadius: isBar ? 7 : 6, style: .continuous).fill(Color.primary.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(meetings.assistantUnavailableReason != nil)
        .help(tooltip)
        .accessibilityLabel(showsAuto ? "\(action.title), automatic" : action.title)
        .accessibilityHint(showsCue ? "A question is waiting for an answer" : "")
    }
}

/// What is switched off or on hold, in words, so it never rests on a colour or a flat meter alone:
/// "Paused" next to the timer, and "Not transcribing me" when the microphone is not being transcribed.
/// The badge says what TaskBar stopped doing: the call still hears the person, which the tooltip says.
struct PanelStateWords: View {
    /// Without the words only the slashed microphone is drawn: for the strip, when its row is full.
    var showsWords = true

    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        if meetings.isMicrophoneMuted {
            HStack(spacing: 3) {
                Image(systemName: "mic.slash").font(.system(size: 10, weight: .semibold))
                if showsWords {
                    Text(MeetingLabels.microphoneOff).font(.system(size: 10.5, weight: .semibold))
                }
            }
            .foregroundStyle(Design.amberText)
            .fixedSize()
            .help(MeetingLabels.microphoneOffHelp(screenRecordingRuns: screenRecording.phase.showsStopControl))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Not transcribing your microphone. The call still hears you.")
        }
    }
}

/// A line the panel has for the person: what is wrong, or something it says once. Amber for what
/// needs attention, grey for what is only said.
struct PanelNoticeView: View {
    let notice: PanelNotice
    /// Tighter, with the buttons beside the text, for the compact strip.
    var isCompact = false

    private var tint: Color { notice.tone == .amber ? .orange : .secondary }

    var body: some View {
        HStack(alignment: isCompact ? .center : .top, spacing: 7) {
            if notice.showsProgress {
                ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14)
            } else {
                Image(systemName: notice.symbol)
                    .font(.system(size: 11))
                    .foregroundStyle(tint)
                    .padding(.top, isCompact ? 0 : 1.5)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(notice.text)
                    .font(.system(size: isCompact ? 11 : 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(isCompact ? 2 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = notice.detail, !isCompact {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !isCompact, !notice.actions.isEmpty { actions }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isCompact, !notice.actions.isEmpty { actions }
            if let onDismiss = notice.onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                        .frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, isCompact ? 4 : 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(notice.tone == .amber ? 0.10 : 0.07)))
        .accessibilityElement(children: .contain)
        // The lines said once are marked as seen when they are drawn, and a notice that takes the
        // place of another (the strip has room for one) is drawn again under its own id.
        .onChange(of: notice.id, initial: true) { notice.onDisplay?() }
    }

    private var actions: some View {
        HStack(spacing: 5) {
            ForEach(notice.actions) { action in
                PillButton(title: action.title, symbol: isCompact ? nil : action.symbol, tint: .secondary, action: action.run)
                    .disabled(action.isDisabled)
                    .help(action.help ?? "")
            }
        }
        .fixedSize()
    }
}
