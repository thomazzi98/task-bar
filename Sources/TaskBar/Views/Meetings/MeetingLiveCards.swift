import SwiftUI
import TaskBarCore

/// The meeting in progress: its title and time, both meters, and the controls the strip also
/// offers. A click on its head opens the live screen, with the transcript and the questions.
struct LiveMeetingCard: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        let isPaused = meetings.phase == .paused
        VStack(alignment: .leading, spacing: 9) {
            Button {
                meetings.showLiveDetail()
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Circle().fill(isPaused ? Color.orange : Color.red).frame(width: 8, height: 8)
                        if isPaused {
                            Chip(text: "Paused", tint: .orange)
                        } else {
                            Text("Recording")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(meetings.timerText(at: context.date))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        }
                        Spacer()
                        HStack(spacing: 5) { MeterPair() }.fixedSize()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(meetings.liveTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open the transcript and the questions")
            .accessibilityHint("Opens the transcript and the questions")

            if !meetings.hearsOtherSide {
                HStack(spacing: 6) {
                    Chip(text: "Only your side is being transcribed", tint: .orange)
                    Spacer(minLength: 0)
                    PillButton(title: "Open Privacy Settings", symbol: "gearshape", tint: .secondary) {
                        Opener.openSystemSettings(pane: "com.apple.preference.security?Privacy_AudioCapture")
                    }
                }
            }
            if let notice = meetings.sourceNotice {
                NoticeBanner(text: notice)
            }
            if let notice = meetings.attachmentNotice {
                NoticeBanner(text: notice, symbol: "paperclip", tint: .secondary)
            }
            if let reason = meetings.assistantUnavailableReason {
                NoticeBanner(text: reason, symbol: "info.circle", tint: .secondary)
            }

            HStack(spacing: 6) {
                PillButton(title: "Show panel", symbol: "rectangle.on.rectangle", isProminent: true) {
                    meetings.openPanel()
                }
                PillButton(title: isPaused ? "Resume" : "Pause", symbol: isPaused ? "play.fill" : "pause.fill", tint: .secondary) {
                    meetings.togglePause()
                }
                Spacer(minLength: 0)
                ConfirmButton(
                    symbol: "stop.fill",
                    confirmTitle: "Stop and summarize",
                    help: "Stop recording",
                    look: .pill(title: "Stop")
                ) {
                    meetings.stopRecording()
                }
                .disabled(meetings.isStopping)
            }
        }
        .meetingCard()
    }
}

/// The meeting that just ended while its summary is written. A click opens it, and the summary
/// streams in as it is written.
struct SummarizingCard: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if let entry = meetings.finishedEntry { meetings.openInMeetings(entry) }
            } label: {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meetings.liveTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text("Summarizing…")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the meeting while its summary is written")

            // Summarizing can take minutes, and nothing else can start meanwhile.
            PillButton(title: "Skip summary", symbol: "forward.end", tint: .secondary) { meetings.skipSummary() }
                .help("Stop writing the summary and save the meeting as it is")
        }
        .meetingCard()
    }
}

/// The live meeting on a screen of its own: what has been said so far and what has been asked,
/// for the moments the panel is hidden. The popover closes when it loses focus, so this is a place
/// to read, not the display to watch during the call.
struct LiveMeetingDetailView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @State private var segment = LiveSegment.transcript

    private enum LiveSegment: Hashable {
        case transcript, questions
    }

    var body: some View {
        VStack(spacing: 0) {
            BackBar(title: "Meetings", onBack: { _ = meetings.stepBack() }) {
                PillButton(title: "Show panel", symbol: "rectangle.on.rectangle", tint: .secondary) {
                    meetings.openPanel()
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(meetings.phase == .paused ? Color.orange : Color.red)
                        .frame(width: 8, height: 8)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(meetings.timerText(at: context.date))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                    if meetings.phase == .paused { Chip(text: "Paused", tint: .orange) }
                    Spacer()
                    HStack(spacing: 5) { MeterPair() }.fixedSize()
                }
                Text(meetings.liveTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                SegmentedControl(
                    options: [(value: LiveSegment.transcript, label: "Transcript"), (value: .questions, label: "Q&A")],
                    selection: $segment
                )
            }
            .padding(.horizontal, Design.gutter)
            .padding(.bottom, 8)

            Divider().opacity(0.6)

            switch segment {
            case .transcript:
                LiveTranscriptList()
            case .questions:
                ScrollView {
                    MeetingQAList(
                        items: meetings.cards.map { MeetingQAItem(card: $0) },
                        folder: nil,
                        emptyMessage: "Nothing has been asked yet. Use the panel's buttons or its ask field."
                    )
                    .padding(.horizontal, Design.gutter)
                    .padding(.vertical, 10)
                }
            }
        }
    }
}

/// The conversation so far, with what is being said now at its end.
private struct LiveTranscriptList: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        let volatileLines = [MeetingSpeaker.them, .me].compactMap { speaker -> (MeetingSpeaker, String)? in
            let text = (meetings.volatile[speaker] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : (speaker, text)
        }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    if meetings.turns.isEmpty, volatileLines.isEmpty {
                        Text("Listening… words appear here as people speak.")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    ForEach(meetings.turns) { turn in
                        TranscriptTurnRow(
                            time: turn.start,
                            name: meetings.speakerNames.name(for: turn.speaker),
                            text: turn.text,
                            isQuestion: turn.speaker == .them && QuestionCue.isQuestion(turn.text)
                        )
                    }
                    ForEach(volatileLines, id: \.0) { speaker, text in
                        TranscriptTurnRow(time: nil, name: meetings.speakerNames.name(for: speaker), text: text, isVolatile: true)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, Design.gutter)
                .padding(.vertical, 10)
            }
            .onChange(of: meetings.turns.last?.id) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: meetings.turns.last?.text) { proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}
