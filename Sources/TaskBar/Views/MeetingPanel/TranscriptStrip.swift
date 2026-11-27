import SwiftUI
import TaskBarCore

/// One line of the conversation as the panel draws it.
struct PanelTranscriptLine: Identifiable, Equatable {
    var id: String
    var name: String
    var text: String
    /// Words still being recognised: drawn in the tertiary colour, and replaced by the final text.
    var isVolatile: Bool
    /// The other side asked something: marked with an accent bar.
    var isQuestion: Bool
}

extension MeetingsViewModel {
    /// The conversation so far with what is being said right now at its end.
    func transcriptLines(last limit: Int? = nil) -> [PanelTranscriptLine] {
        let shownTurns = limit.map { Array(turns.suffix($0)) } ?? turns
        var lines = shownTurns.map { turn in
            PanelTranscriptLine(
                id: turn.id,
                name: speakerNames.name(for: turn.speaker),
                text: turn.text,
                isVolatile: false,
                isQuestion: turn.speaker == .them && QuestionCue.isQuestion(turn.text)
            )
        }
        for speaker in [MeetingSpeaker.them, .me] {
            let partial = (volatile[speaker] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !partial.isEmpty else { continue }
            lines.append(PanelTranscriptLine(
                id: "volatile-\(speaker.rawValue)",
                name: speakerNames.name(for: speaker),
                text: partial,
                isVolatile: true,
                isQuestion: false
            ))
        }
        return lines
    }
}

/// The last three lines of the conversation, always at the bottom. A click opens the whole
/// transcript over the answer.
struct TranscriptStrip: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel

    var body: some View {
        let lines = meetings.transcriptLines(last: 3).suffix(3)
        Button {
            panel.isTranscriptExpanded = true
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                if lines.isEmpty {
                    Text("Listening… words appear here as people speak.")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                ForEach(lines) { TranscriptRow(line: $0, isCompact: true) }
            }
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .bottomLeading)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .clipped()
            .overlay(alignment: .topTrailing) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.quaternary)
                    .padding(.top, 4)
                    .padding(.trailing, 8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show the whole transcript")
        .accessibilityLabel("Transcript")
        .accessibilityHint("Shows the whole transcript")
    }
}

/// The whole transcript, scrolling, over the answer card. Stays at the end while new words arrive.
struct FullTranscriptView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel

    var body: some View {
        let lines = meetings.transcriptLines()
        VStack(spacing: 0) {
            HStack {
                Text("TRANSCRIPT")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                PillButton(title: "Back to answer", symbol: "chevron.down", tint: .secondary) {
                    panel.isTranscriptExpanded = false
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if lines.isEmpty {
                            Text("Nothing has been said yet.")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                        }
                        ForEach(lines) { TranscriptRow(line: $0, isCompact: false) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                }
                .onChange(of: lines.last) { proxy.scrollTo("end", anchor: .bottom) }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }
}

/// A speaker's name beside what they said. Speakers are told apart by the name, never by colour
/// alone.
private struct TranscriptRow: View {
    let line: PanelTranscriptLine
    /// One line, cut from the front so the newest words stay visible.
    let isCompact: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(line.name)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 44, alignment: .leading)
            Text(line.text)
                .font(.system(size: 12.5))
                .foregroundStyle(line.isVolatile ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .lineLimit(isCompact ? 1 : nil)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: !isCompact)
        }
        // The bar sits in the margin, so a question's text lines up with every other line's.
        .overlay(alignment: .leading) {
            if line.isQuestion {
                RoundedRectangle(cornerRadius: 1).fill(Color.accentColor).frame(width: 2.5).offset(x: -8)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(line.name): \(line.text)\(line.isQuestion ? ", a question" : "")")
    }
}
