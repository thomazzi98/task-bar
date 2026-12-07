import AppKit
import ImageIO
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
    /// Plays the screen recording this line falls inside, from this moment. Nil for a line no
    /// recording holds, which has no control.
    var playsVideo: (() -> Void)?
    /// Some line of the transcript has a control, so every line leaves room for it and the times and
    /// names stay in line.
    var reservesPlaySlot = false

    @State private var isHovered = false
    /// Draws the control on every line that has one, hovered or not. Only the snapshot renderer sets it:
    /// a picture has no pointer.
    @MainActor static var alwaysShowsPlayControl = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if reservesPlaySlot {
                playControl
            }
            Text(time.map(TranscriptMarkdown.timecode) ?? "")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
            Text(name)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 46, alignment: .leading)
            // Words still being recognised end in an ellipsis: they may change. Faintness would say the
            // same, but at about 2:1 it cannot be read.
            Text(isVolatile ? text + "\u{2026}" : text)
                .font(.system(size: 12.5))
                .lineSpacing(1.5)
                .foregroundStyle(isVolatile ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .overlay(alignment: .leading) {
            if isQuestion {
                RoundedRectangle(cornerRadius: 1).fill(Color.accentColor).frame(width: 2.5).offset(x: -6)
            }
        }
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name): \(text)")
        .accessibilityAction(named: RecordingPlayerRules.lineControlHelp) { playsVideo?() }
    }

    /// A small play control that shows when the pointer is over the line, so the transcript does not
    /// become a wall of icons. The room is always there; the control is only drawn on a line that a
    /// recording holds.
    private var playControl: some View {
        Group {
            if let playsVideo {
                Button(action: playsVideo) {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.accentColor)
                        .opacity(isHovered || Self.alwaysShowsPlayControl ? 1 : 0)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(RecordingPlayerRules.lineControlHelp)
                .accessibilityHidden(true)
            } else {
                Color.clear
            }
        }
        .frame(width: 16, height: 14)
    }
}

/// The transcript of a saved meeting.
struct MeetingTranscriptList: View {
    let turns: [SpeakerTurn]
    let names: SpeakerNames
    /// The turn a link from the summary took the person to, drawn so the eye finds it.
    var highlightedID: String?
    /// The screen recordings of the meeting. A line that falls inside one gets a control that plays it
    /// from that moment. Without any, the transcript is as it always was.
    var recordings: [ScreenRecordingItem] = []
    /// Plays a line's moment in a recording.
    var onPlay: ((_ moment: TranscriptVideoMoment, _ turn: SpeakerTurn) -> Void)?

    var body: some View {
        if turns.isEmpty {
            Text("No transcript was saved for this meeting.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let timelines = recordings.filter { !$0.isMissing }.compactMap { item in
                item.timeline.map { (id: item.id, timeline: $0) }
            }
            let moments = timelines.isEmpty ? [:] : Dictionary(
                turns.compactMap { turn in
                    TranscriptVideo.moment(atMeetingTime: turn.start, in: timelines).map { (turn.id, $0) }
                },
                uniquingKeysWith: { first, _ in first }
            )
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(turns) { turn in
                    TranscriptTurnRow(
                        time: turn.start,
                        name: names.name(for: turn.speaker),
                        text: turn.text,
                        isQuestion: turn.speaker == .them && QuestionCue.isQuestion(turn.text),
                        playsVideo: onPlay.flatMap { onPlay in
                            moments[turn.id].map { moment in { onPlay(moment, turn) } }
                        },
                        reservesPlaySlot: onPlay != nil && !moments.isEmpty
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
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Lazy: a card, and the screenshot it may hold, is made when it is scrolled to.
            LazyVStack(alignment: .leading, spacing: 10) {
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
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(item.title.uppercased())
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let asked = item.askedAt {
                    Text(TranscriptMarkdown.timecode(asked))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("after the meeting").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                if item.state == .interrupted { Chip(text: "interrupted", tint: Design.amberText) }
                Spacer(minLength: 0)
                // The follow-up email is the point of asking afterwards: it is taken in one click,
                // as the raw text, from any finished card.
                if !item.isInFlight, !item.text.isEmpty {
                    PillButton(title: "Copy", symbol: "doc.on.doc", tint: .secondary) {
                        Opener.copyToPasteboard(item.text)
                        appState.showToast("Copied")
                    }
                    .help("Copy this answer")
                }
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
                    .foregroundStyle(Design.amberText)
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
///
/// A small copy is decoded away from the main thread: a screenshot is a full-screen JPEG, and a
/// list of answers with ten of them would hold them all, decoded, and stall the window while it did.
private struct MeetingScreenshotThumbnail: View {
    let url: URL
    @State private var image: NSImage?
    @State private var isMissing = false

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
            } else if isMissing {
                Label("The screenshot is no longer in the meeting's folder", systemImage: "photo")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                // Room for the picture that is coming, so the card does not jump when it arrives.
                Color.clear.frame(width: 1, height: 1)
            }
        }
        .task(id: url) {
            image = await Self.thumbnail(of: url)
            isMissing = image == nil && !FileManager.default.fileExists(atPath: url.path)
        }
    }

    /// Twice the size it is drawn at, for a Retina display.
    private nonisolated static let thumbnailPixels = 440

    private static func thumbnail(of url: URL) async -> NSImage? {
        await Task.detached(priority: .utility) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = ImageBuffers.thumbnail(from: source, maximumPixelSize: thumbnailPixels)
            else { return nil }
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }.value
    }

    /// The picture's size reduced to fit a thumbnail, keeping its proportions and never enlarging it.
    private static func fitted(_ size: CGSize) -> CGSize {
        let limit = CGSize(width: 220, height: 130)
        guard size.width > 0, size.height > 0 else { return limit }
        let scale = min(limit.width / size.width, limit.height / size.height, 1)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}
