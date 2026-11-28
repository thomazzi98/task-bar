import AppKit
import SwiftUI
import TaskBarCore

/// One turn of the conversation: when it started, who spoke and what was said. Speakers are told
/// apart by their name, never by colour alone, and the text can be selected.
struct TranscriptTurnRow: View {
    /// Meeting time the turn started at; nil for words still being recognised.
    let time: TimeInterval?
    let name: String
    let text: String
    /// The other side asked something: marked with an accent bar in the margin.
    var isQuestion = false
    var isVolatile = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(time.map(TranscriptMarkdown.timecode) ?? "")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 40, alignment: .trailing)
            Text(name)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 46, alignment: .leading)
            Text(text)
                .font(.system(size: 12.5))
                .lineSpacing(1.5)
                .foregroundStyle(isVolatile ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .overlay(alignment: .leading) {
            if isQuestion {
                RoundedRectangle(cornerRadius: 1).fill(Color.accentColor).frame(width: 2.5).offset(x: -6)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name): \(text)")
    }
}

/// The transcript of a saved meeting.
struct MeetingTranscriptList: View {
    let turns: [SpeakerTurn]
    let names: SpeakerNames
    /// The turn a link from the summary took the person to, drawn so the eye finds it.
    var highlightedID: String?

    var body: some View {
        if turns.isEmpty {
            Text("No transcript was saved for this meeting.")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(turns) { turn in
                    TranscriptTurnRow(
                        time: turn.start,
                        name: names.name(for: turn.speaker),
                        text: turn.text,
                        isQuestion: turn.speaker == .them && QuestionCue.isQuestion(turn.text)
                    )
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(highlightedID == turn.id ? 0.14 : 0))
                            .padding(.horizontal, -4)
                    )
                    .id(turn.id)
                }
            }
        }
    }
}

/// What was asked of the assistant, in order: the question, a screenshot thumbnail where one was
/// sent, and the answer.
struct MeetingQAList: View {
    let items: [MeetingQAItem]
    /// Where screenshots are looked for. Nil when there are none to show.
    let folder: MeetingFolder?
    let emptyMessage: String

    var body: some View {
        if items.isEmpty {
            Text(emptyMessage)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(items) { item in
                    MeetingQACard(item: item, folder: folder)
                }
            }
        }
    }
}

private struct MeetingQACard: View {
    let item: MeetingQAItem
    let folder: MeetingFolder?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(item.title.uppercased())
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let asked = item.askedAt {
                    Text(TranscriptMarkdown.timecode(asked))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.tertiary)
                } else {
                    Text("after the meeting").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
                if item.state == .interrupted { Chip(text: "interrupted", tint: .orange) }
                Spacer(minLength: 0)
            }

            if let question = item.question, !question.isEmpty {
                Text(question)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1).fill(Color.secondary.opacity(0.4)).frame(width: 2)
                    }
                    .textSelection(.enabled)
            }
            if let path = item.screenshotPath, let folder {
                MeetingScreenshotThumbnail(url: folder.resolve(relativePath: path))
            }

            switch item.state {
            case .thinking:
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small).scaleEffect(0.8)
                    Text("Thinking…").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            case .streaming, .done, .interrupted:
                if !item.text.isEmpty {
                    MarkdownPreview(text: item.text, scrolls: false, baseSize: 12.5, insets: EdgeInsets(), linksTimecodes: true)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
        .opensOnlyWebLinks()
        .accessibilityElement(children: .contain)
    }
}

/// A screenshot sent during the meeting, small. A click opens it in the default viewer.
private struct MeetingScreenshotThumbnail: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(nsImage: image)
                        .resizable()
                        .frame(width: Self.fitted(image.size).width, height: Self.fitted(image.size).height)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help("Open the screenshot")
                .accessibilityLabel("Screenshot sent with this question")
            } else if !FileManager.default.fileExists(atPath: url.path) {
                Label("The screenshot is no longer in the meeting's folder", systemImage: "photo")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            } else {
                // Something for `onAppear` to attach to: a view with no content never appears.
                Color.clear.frame(width: 1, height: 1)
            }
        }
        .onAppear { image = NSImage(contentsOf: url) }
    }

    /// The picture's size reduced to fit a thumbnail, keeping its proportions and never enlarging it.
    private static func fitted(_ size: CGSize) -> CGSize {
        let limit = CGSize(width: 220, height: 130)
        guard size.width > 0, size.height > 0 else { return limit }
        let scale = min(limit.width / size.width, limit.height / size.height, 1)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}
