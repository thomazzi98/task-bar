import SwiftUI
import TaskBarCore

/// The panel as a strip of two rows: the keys and the state on top, the answer under them across
/// the whole width at the person's own text size. Before the first answer there is one line under
/// the keys, saying what is going on. Typing a question opens a field inside it, without leaving
/// the strip.
struct CompactPanelView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(MeetingPanelModel.self) private var panel
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Four labelled keys, both meters, the language and the window buttons do not all fit
            // in the narrowest strip with their key caps, so the caps are the first thing to go. With
            // the microphone not transcribed, the words saying so are long; the keys keep their names
            // before they keep those, and the slashed microphone on its own still says it.
            ViewThatFits(in: .horizontal) {
                controls(showsCaps: true, showsBadgeWords: true)
                controls(showsCaps: false, showsBadgeWords: true)
                controls(showsCaps: false, showsBadgeWords: false)
            }
            .frame(height: 28)

            if let notice = meetings.compactNotice(settings: settings) {
                PanelNoticeView(notice: notice, isCompact: true)
            }
            answerRow
            if panel.isAskingInCompact {
                AskField(isCompact: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(PanelDragRegion())
    }

    // MARK: Row 1

    private func controls(showsCaps: Bool, showsBadgeWords: Bool) -> some View {
        HStack(spacing: 4) {
            RecordingIndicator().fixedSize()
            PanelStateWords(showsWords: showsBadgeWords)
            Spacer(minLength: 0)
            MeetingKeyButton(
                shortcut: .answer, action: .answerLastQuestion, help: "answer the last question",
                style: .compact, showsCue: meetings.questionIsWaiting, showsCap: showsCaps, showsAuto: meetings.answersAutomatically
            )
            MeetingKeyButton(
                shortcut: .say, action: .whatToSayNow, help: "suggest what to say next", style: .compact, showsCap: showsCaps
            )
            MeetingKeyButton(
                shortcut: .screen, action: .screenshot(question: nil), help: MeetingLabels.screenKeyHelp,
                style: .compact, showsCap: showsCaps
            )
            MeetingKeyButton(
                shortcut: .recap, action: .catchUp, help: "recap the last five minutes", style: .compact, showsCap: showsCaps
            )
            Spacer(minLength: 0)
            MeterPair().fixedSize()
            LanguageSwitch()
            ExposureChip()
            RemoteViewChip()
            PanelMenu()
            PanelIconButton(symbol: "chevron.down", help: "Expand the panel", width: 19, action: panel.toggleCompact)
            PanelIconButton(
                symbol: "xmark", help: PanelHint.hide(shortcut: settings.meetingPanelShortcut?.display), width: 19, action: panel.hide
            )
        }
    }

    // MARK: Row 2

    @ViewBuilder
    private var answerRow: some View {
        let size = settings.panelTextSize.bodyPointSize
        HStack(alignment: .top, spacing: 6) {
            Group {
                if let card = meetings.currentCard {
                    cardText(card, size: size)
                } else {
                    placeholder
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            if let card = meetings.currentCard {
                cardControls(card)
            }
        }
    }

    @ViewBuilder
    private func cardText(_ card: AnswerCard, size: CGFloat) -> some View {
        switch card.state {
        case .thinking:
            CompactThinking(card: card, size: size)
        case .failed(let message):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: min(size, 13)))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                PillButton(title: "Retry", symbol: "arrow.clockwise", tint: .secondary) { meetings.retry(card) }
            }
        case .streaming, .done, .interrupted:
            answerText(card, size: size)
                .font(.system(size: size))
                .lineLimit(panel.compactAnswerLayout.lines)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { panel.toggleCompact() }
                // The question this card answered, when it had one: the strip has no room to show it.
                .help(card.askedQuestion.map { "Asked: \($0)\n\nClick to open the full panel" } ?? "Open the full panel")
                .accessibilityLabel("\(card.isAutomatic ? "Automatic answer" : card.compactKind ?? "Answer"): \(card.compactText)")
                .accessibilityAddTraits(.isButton)
        }
    }

    /// What the answer row says. Every kind of card but Answer starts with its name, in a heavier
    /// weight, so a recap is not taken for the answer to the question above it.
    private func answerText(_ card: AnswerCard, size: CGFloat) -> Text {
        guard let kind = card.compactKind else { return Text(card.compactText) }
        var prefix = AttributedString(kind + " \u{00B7} ")
        prefix.font = .system(size: size, weight: .semibold)
        prefix.foregroundColor = Color.secondary
        return Text(prefix + AttributedString(card.compactText))
    }

    /// Copy, and the way back through earlier answers when there are some. An answer cut at six
    /// lines has one more: the way to the rest of it.
    private func cardControls(_ card: AnswerCard) -> some View {
        HStack(spacing: 0) {
            if !card.text.isEmpty {
                CompactStepButton(symbol: "doc.on.doc", help: "Copy the answer", isEnabled: true, action: meetings.copyCurrentAnswer)
            }
            if meetings.cards.count > 1, let index = meetings.currentCardIndex {
                CompactStepButton(
                    symbol: "chevron.left", help: "Previous answer (\(index + 1) of \(meetings.cards.count))",
                    isEnabled: index > 0, action: meetings.selectPreviousCard
                )
                CompactStepButton(
                    symbol: "chevron.right", help: meetings.newerAnswerWaiting ? "A newer answer arrived" : "Next answer",
                    isEnabled: index < meetings.cards.count - 1, showsDot: meetings.newerAnswerWaiting,
                    action: meetings.selectNextCard
                )
            }
            if panel.compactAnswerLayout.isCut {
                CompactStepButton(symbol: "chevron.down", help: "Show the whole answer", isEnabled: true, action: panel.toggleCompact)
            }
        }
        .fixedSize()
    }

    /// Before the first answer: what the strip is waiting for, or the last thing said.
    private var placeholder: some View {
        let text: String
        if meetings.phase == .paused {
            text = "Paused. Nothing is being transcribed."
        } else if meetings.otherSide == .waiting, meetings.turns.last(where: { $0.speaker == .them }) == nil {
            text = OtherSideStatus.waitingText
        } else if let line = meetings.transcriptLines(last: 1).last {
            text = "\(line.name): \(line.text)"
        } else {
            text = "Listening…"
        }
        return Text(text)
            .font(.system(size: 11.5))
            // What the strip is waiting for is information, not decoration: tertiary text is too faint to read.
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.head)
            .accessibilityLabel("Latest transcript line")
    }
}

/// A 24 pt button for the compact strip's answer row: the size the pointer can hit without care.
private struct CompactStepButton: View {
    let symbol: String
    let help: String
    let isEnabled: Bool
    /// A small dot: the answer this steps to is one that arrived while another was being read.
    var showsDot = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isEnabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(.quaternary))
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(isEnabled && isHovered ? 0.07 : 0))
                )
                .overlay(alignment: .topTrailing) {
                    if showsDot { Circle().fill(Color.accentColor).frame(width: 6, height: 6).padding(3).accessibilityHidden(true) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// "Thinking… 6 s" in the strip's answer row.
private struct CompactThinking: View {
    let card: AnswerCard
    let size: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(Int(context.date.timeIntervalSince(card.requestedAt)), 0)
            HStack(spacing: 7) {
                ProgressView().controlSize(.small).scaleEffect(0.8)
                Text(card.activity ?? "Thinking…")
                    .font(.system(size: size))
                    .foregroundStyle(.secondary)
                if seconds >= 2 {
                    Text("\(seconds) s")
                        .font(.system(size: size).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Thinking")
    }
}
