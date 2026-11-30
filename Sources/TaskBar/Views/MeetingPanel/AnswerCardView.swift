import SwiftUI
import TaskBarCore

/// One answer at a time, always from its top: what was asked, the answer as it streams in, and
/// the few things to do with it. `‹ 3 of 4 ›` walks back through the earlier ones.
struct AnswerCardView: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        if let card = meetings.currentCard {
            VStack(alignment: .leading, spacing: 8) {
                CardMeta(card: card)
                // One scroll view per card: a new card starts at its top instead of where the
                // last one was left.
                ScrollView {
                    CardBody(card: card)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(card.id)
                CardActions(card: card)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .onChange(of: card.state) { _, state in
                // Announced once, when the answer is complete, and not for every word.
                guard state == .done else { return }
                AccessibilityNotification.Announcement("\(card.isAutomatic ? "Automatic answer" : "Answer") ready. \(card.firstLine)").post()
            }
        } else {
            EmptyAnswer()
        }
    }
}

/// "ANSWER 12:31" on the left, `‹ 3 of 4 ›` on the right.
private struct CardMeta: View {
    let card: AnswerCard
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        HStack(spacing: 6) {
            Text(card.action.title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(TranscriptMarkdown.timecode(card.askedAt))
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            // Said quietly, and once: the assistant answered because the other side asked something.
            if card.isAutomatic {
                Chip(text: "Auto")
                    .help("The assistant answered this by itself because the other side asked a question")
                    .accessibilityLabel("Answered automatically")
            }
            // Which model wrote it, quietly: after a switch the cards say who answered what.
            if let model = card.model.map(MeetingModelChoice.init(storedValue:)) {
                Text(model.shortLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(-1)
                    .help("Model: \(model.title)")
            }
            if card.state == .interrupted {
                Chip(text: "interrupted", tint: Design.amberText)
            }
            Spacer(minLength: 4)
            if meetings.cards.count > 1, let index = meetings.currentCardIndex {
                HStack(spacing: 2) {
                    stepButton(symbol: "chevron.left", help: "Previous answer (⌘[)", isEnabled: index > 0) {
                        meetings.selectPreviousCard()
                    }
                    Text("\(index + 1) of \(meetings.cards.count)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    stepButton(
                        symbol: "chevron.right",
                        help: meetings.newerAnswerWaiting ? "A newer answer arrived (⌘])" : "Next answer (⌘])",
                        isEnabled: index < meetings.cards.count - 1
                    ) {
                        meetings.selectNextCard()
                    }
                    .overlay(alignment: .topTrailing) {
                        // Where the person is reading was not moved; this says there is more.
                        if meetings.newerAnswerWaiting {
                            Circle().fill(Color.accentColor).frame(width: 6, height: 6).padding(3).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }

    private func stepButton(symbol: String, help: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(isEnabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(.quaternary))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// What the card says: a thinking line, the answer, or why there is none.
private struct CardBody: View {
    let card: AnswerCard
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if card.screenshotPath != nil {
                CardScreenshot(card: card)
            }
            if let question = card.question, !question.isEmpty {
                Text(question)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1).fill(Color.secondary.opacity(0.4)).frame(width: 2)
                    }
            }
            switch card.state {
            case .thinking:
                ThinkingLine(card: card)
            case .failed(let message):
                if !card.text.isEmpty { AnswerText(text: card.text) }
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Design.amberText)
                    .labelStyle(NoticeLabelStyle())
            case .streaming, .done, .interrupted:
                AnswerText(text: card.text)
                if let activity = card.activity, card.isInFlight {
                    Text(activity)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            if let notice = card.notice {
                Label(notice, systemImage: "gauge.with.dots.needle.67percent")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .labelStyle(NoticeLabelStyle())
            }
        }
    }
}

/// The answer, in the panel's text size: its first line larger, the rest as Markdown.
private struct AnswerText: View {
    let text: String
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        let size = settings.panelTextSize
        let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
        VStack(alignment: .leading, spacing: 6) {
            if let headline = parts.first {
                Text(InlineMarkdown.attributed(String(headline)))
                    .font(.system(size: size.headlinePointSize, weight: .semibold))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if parts.count > 1 {
                MarkdownPreview(
                    text: String(parts[1]),
                    scrolls: false,
                    baseSize: size.bodyPointSize,
                    insets: EdgeInsets()
                )
            }
        }
        .opensOnlyWebLinks()
    }
}

/// "Thinking… 6 s": a counter, so a slow answer is visibly slow and not stuck.
private struct ThinkingLine: View {
    let card: AnswerCard

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(Int(context.date.timeIntervalSince(card.requestedAt)), 0)
            HStack(spacing: 7) {
                ProgressView().controlSize(.small).scaleEffect(0.8)
                Text(card.activity ?? "Thinking…")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                if seconds >= 2 {
                    Text("\(seconds) s")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Thinking")
    }
}

/// An icon beside wrapped text, aligned at the top.
private struct NoticeLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.font(.system(size: 11))
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Copy, Stop and Retry, at the foot of the card.
private struct CardActions: View {
    let card: AnswerCard
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            if case .failed(let message) = card.state, message == MeetingSession.notSignedInMessage {
                PillButton(title: "Copy command", symbol: "doc.on.doc", tint: .secondary) { meetings.copySignInCommand() }
            }
            if case .failed(let message) = card.state, message == ScreenCaptureFailure.notPermittedMessage {
                PillButton(title: "Open Privacy Settings", symbol: "gearshape", tint: .secondary) {
                    Opener.openSystemSettings(pane: PrivacyPane.screenRecording)
                }
            }
            if case .failed = card.state {
                PillButton(title: "Retry", symbol: "arrow.clockwise") { meetings.retry(card) }
            }
            if !card.text.isEmpty {
                PillButton(title: "Copy", symbol: "doc.on.doc", tint: .secondary) { meetings.copyCurrentAnswer() }
                    .help("Copy the answer (⌘C)")
            }
            if card.isInFlight {
                PillButton(title: "Stop", symbol: "stop.fill", tint: .secondary) { meetings.stopCurrentAnswer() }
                    .help("Stop the answer (⌘.)")
            }
        }
        .frame(minHeight: 22)
    }
}

/// What the card shows before anything has been asked.
private struct EmptyAnswer: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: "text.bubble")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.tertiary)
            Text(meetings.assistantUnavailableReason == nil ? "No answers yet" : "Transcript only")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(meetings.assistantUnavailableReason
                ?? "Use a button below when you want help, or ask about the meeting.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
