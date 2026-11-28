import SwiftUI
import TaskBarCore

/// The panel's content: the Ready card before a recording, the live panel (full or compact)
/// during one, and the Done card after it.
struct MeetingPanelRootView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(SettingsStore.self) private var settings
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isHovered = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(surface)
            .overlay(alignment: .top) { exposureDetails }
            .overlay(alignment: .top) { modelNameCard }
            .overlay(alignment: .bottom) { toast }
            .overlay(
                RoundedRectangle(cornerRadius: PopoverPanel.cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
            )
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: meetings.toast)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Meeting panel")
    }

    @ViewBuilder
    private var content: some View {
        switch meetings.phase {
        case .idle, .preparing:
            ReadyCardView()
        case .recording, .paused:
            if panel.isCompact { CompactPanelView() } else { LivePanelView() }
        case .summarizing, .done:
            DoneCardView()
        }
    }

    /// The panel's own background. It is opaque unless the user chose a see-through panel, and
    /// opaque again under the pointer or with Reduce Transparency on, so text is never read
    /// through a busy window behind it.
    private var surface: some View {
        let opacity = (reduceTransparency || isHovered) ? 1 : settings.panelOpacity.value
        return Color(nsColor: .windowBackgroundColor).opacity(opacity)
    }

    /// The card behind the header's exposure chip, under the header and over the answer. It
    /// scrolls when the panel is too short for it.
    @ViewBuilder
    private var exposureDetails: some View {
        if panel.isShowingExposureDetails, meetings.phase.isLive, !panel.isCompact {
            ViewThatFits(in: .vertical) {
                ExposureDetails()
                ScrollView { ExposureDetails() }
            }
            .padding(.top, 42)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    /// The card for typing a model's name, in the same place as the share check's.
    @ViewBuilder
    private var modelNameCard: some View {
        if panel.isChoosingModelName, meetings.phase.isLive, !panel.isCompact {
            ModelNameCard(
                onUse: { meetings.switchModel(to: $0) },
                onClose: { panel.isChoosingModelName = false }
            )
            .padding(.top, 42)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private var toast: some View {
        if let message = meetings.toast {
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                .padding(.bottom, 70)
                .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                .id(message)
                .allowsHitTesting(false)
        }
    }
}

/// The full panel while a meeting records: header, the answer, the four keys, the conversation
/// and the question box, top to bottom. The transcript can take the answer's place.
struct LivePanelView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader()
            Divider().opacity(0.6)

            if let notice = meetings.assistantNotice, meetings.assistantUnavailableReason == nil {
                NoticeBanner(text: notice)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
            }
            if let notice = meetings.sourceNotice {
                NoticeBanner(text: notice)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
            }
            if let hint = meetings.preflight.speakersHint {
                NoticeBanner(
                    text: hint, symbol: "speaker.wave.2.fill", tint: .secondary,
                    onDismiss: meetings.preflight.dismissSpeakersHint
                )
                .padding(.horizontal, 10)
                .padding(.top, 8)
            }
            if !meetings.hearsOtherSide {
                OtherSideNotice()
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
            }

            if panel.isTranscriptExpanded {
                FullTranscriptView()
                    .frame(maxHeight: .infinity)
            } else {
                AnswerCardView()
                    .frame(maxHeight: .infinity)
            }

            Divider().opacity(0.6)
            QuickActionBar()
            if !panel.isTranscriptExpanded {
                Divider().opacity(0.6)
                TranscriptStrip()
            }
            Divider().opacity(0.6)
            AskField()
        }
    }
}

/// Shown when the Mac's audio has been silent since the start: the other side is not being
/// transcribed, and the usual reason is a missing permission. Once the microphone has produced
/// speech and the other side nothing for half a minute, and nobody is talking, it offers the sound
/// check. Nothing here plays a sound by itself.
private struct OtherSideNotice: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        // A timeline, because the offer depends on how long the other side has been silent.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text("Only your side is being transcribed")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if meetings.preflight.isCheckingSound {
                        ProgressView().controlSize(.small).scaleEffect(0.7)
                        Text("Listening…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    } else if meetings.offersSoundCheckDuringMeeting {
                        PillButton(title: "Sound check", symbol: "speaker.wave.2", tint: .secondary) {
                            meetings.runSoundCheck()
                        }
                        .help("Play a short sound and check that TaskBar can hear this Mac's audio")
                    }
                    IconButton(symbol: "gearshape", help: "Open Privacy Settings") {
                        Opener.openSystemSettings(pane: PrivacyPane.systemAudio)
                    }
                }
                if let verdict = meetings.preflight.latestVerdict {
                    Text(verdict.isHeard
                        ? "Heard this Mac's audio, so capture works. The call may be playing somewhere TaskBar cannot hear."
                        : [verdict.title, verdict.advice].compactMap { $0 }.joined(separator: " "))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.10)))
            .accessibilityElement(children: .contain)
        }
    }
}
