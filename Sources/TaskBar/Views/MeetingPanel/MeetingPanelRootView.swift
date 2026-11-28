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
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader()
            Divider().opacity(0.6)

            let notices = meetings.panelNotices(settings: settings)
            if !notices.isEmpty {
                VStack(spacing: 6) {
                    ForEach(notices) { notice in
                        PanelNoticeView(notice: notice)
                    }
                }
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
