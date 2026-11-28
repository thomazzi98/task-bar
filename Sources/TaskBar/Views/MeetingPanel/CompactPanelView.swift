import SwiftUI
import TaskBarCore

/// The panel as a thin strip: the state and meters and the five keys on the left, the latest
/// answer's first line (or the last thing said) on the right, `v` to expand and `×` to hide.
struct CompactPanelView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    RecordingIndicator().fixedSize()
                    HStack(spacing: 4) { MeterPair() }.fixedSize()
                }
                HStack(spacing: 4) {
                    keyButton(.answer, "Answer", .answerLastQuestion, showsCue: meetings.questionIsWaiting)
                    keyButton(.say, "What do I say", .whatToSayNow)
                    keyButton(.screen, "Screen", .screenshot(question: nil))
                    keyButton(.recap, "Catch me up", .recap(minutes: nil))
                    Button {
                        meetings.focusAsk()
                    } label: {
                        KeyCap(label: settings.askShortcut?.keyLabel ?? "Q")
                    }
                    .buttonStyle(.plain)
                    .help("Ask a question")
                    .accessibilityLabel("Ask a question")
                }
            }
            .fixedSize()

            Divider().padding(.vertical, 4).opacity(0.6)

            HStack(alignment: .top, spacing: 5) {
                if let notice = meetings.sourceNotice {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .padding(.top, 1.5)
                        .help(notice)
                        .accessibilityLabel(notice)
                }
                Text(summaryText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(summaryIsPlaceholder ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(summaryIsPlaceholder ? "Latest transcript line" : "Latest answer")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 0) {
                IconButton(symbol: "chevron.down", help: "Expand the panel", action: panel.toggleCompact)
                IconButton(symbol: "xmark", help: "Hide (\(settings.meetingPanelShortcut?.display ?? "⌃⌥M")). Recording continues.", action: panel.hide)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(height: PanelPlacement.compactHeight)
        .background(PanelDragRegion())
    }

    private func keyButton(_ shortcut: MeetingShortcut, _ help: String, _ action: MeetingAction, showsCue: Bool = false) -> some View {
        let combo = settings.shortcut(for: shortcut)
        return Button {
            meetings.run(action)
        } label: {
            KeyCap(label: combo?.keyLabel ?? shortcut.defaultCombo?.keyLabel ?? "")
                .overlay(alignment: .topTrailing) {
                    if showsCue {
                        Circle().fill(Color.accentColor).frame(width: 5, height: 5).offset(x: 2, y: -2)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(meetings.assistantUnavailableReason != nil)
        .help(combo.map { "\(help) (\($0.display))" } ?? help)
        .accessibilityLabel(help)
    }

    /// The latest answer's first line, else the last line of the conversation.
    private var summaryText: String {
        if let card = meetings.currentCard {
            switch card.state {
            case .thinking: return "Thinking…"
            case .failed(let message): return message
            default:
                let line = card.firstLine
                if !line.isEmpty { return line }
            }
        }
        if let line = meetings.transcriptLines(last: 1).last { return "\(line.name): \(line.text)" }
        return "Listening…"
    }

    private var summaryIsPlaceholder: Bool {
        if let card = meetings.currentCard, !card.firstLine.isEmpty || card.state == .thinking { return false }
        return true
    }
}
