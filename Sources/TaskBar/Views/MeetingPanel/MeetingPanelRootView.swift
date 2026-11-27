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
/// transcribed, and the usual reason is a missing permission.
private struct OtherSideNotice: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            Text("Only your side is being transcribed")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            PillButton(title: "Privacy Settings", symbol: "gearshape", tint: .secondary) {
                Opener.openSystemSettings(pane: "com.apple.preference.security?Privacy_ScreenCapture")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.10)))
        .accessibilityElement(children: .combine)
    }
}
