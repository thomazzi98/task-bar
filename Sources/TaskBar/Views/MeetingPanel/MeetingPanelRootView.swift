import SwiftUI
import TaskBarCore

/// The panel's content: the Ready card before a recording, the live panel (full or compact)
/// during one, and the Done card after it.
struct MeetingPanelRootView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(SettingsStore.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(surface)
            .overlay(alignment: .top) { exposureDetails }
            .overlay(alignment: .top) { modelNameCard }
            .overlay(alignment: .top) { remoteDetails }
            .overlay(alignment: .bottom) { toast }
            .overlay(
                RoundedRectangle(cornerRadius: PopoverPanel.cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: meetings.toast)
            // A new answer is what the person pressed a key for. With the transcript open over the
            // answer's place it would stream in where nobody is looking. One the assistant gave by
            // itself is not: it does not take the transcript away from someone who is reading it.
            .onChange(of: meetings.currentCard?.id) {
                if meetings.currentCard?.isAutomatic != true { panel.isTranscriptExpanded = false }
            }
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
        case .done:
            DoneCardView()
        }
    }

    /// The panel's own background: solid, so text is never read through a busy window behind it.
    private var surface: some View {
        Color(nsColor: .windowBackgroundColor)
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

    /// The card for showing the answers on another device, in the same place as the share check's. The
    /// other two cards win when they are open, so the three never sit on top of each other.
    @ViewBuilder
    private var remoteDetails: some View {
        if panel.isShowingRemoteDetails, !panel.isShowingExposureDetails, !panel.isChoosingModelName,
           meetings.phase.isLive, !panel.isCompact {
            ViewThatFits(in: .vertical) {
                RemoteAnswersDetails()
                ScrollView { RemoteAnswersDetails() }
            }
            .padding(.top, 42)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    /// The confirmation at the bottom of the panel. In the full panel it sits above the question box;
    /// the strip has no such room, so there it sits inside the strip, small, over the answer's last
    /// line for the two seconds it lasts and clear of the row of keys.
    @ViewBuilder
    private var toast: some View {
        if let message = meetings.toast {
            let inStrip = panel.isCompact && meetings.phase.isLive
            Text(message)
                .font(.system(size: inStrip ? 11 : 11.5, weight: .medium))
                .padding(.horizontal, inStrip ? 10 : 12)
                .padding(.vertical, inStrip ? 3.5 : 6)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                .padding(.bottom, inStrip ? 4 : 70)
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
