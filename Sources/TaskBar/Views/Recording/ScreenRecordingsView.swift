import SwiftUI
import TaskBarCore

/// Every screen recording, newest first: the ones saved on their own and the ones that belong to
/// meetings. A screen of the Meetings tab like Presets: reached from its home, and Escape or the
/// back bar returns. The folders are read when it opens; nothing watches them.
struct ScreenRecordingsView: View {
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        VStack(spacing: 0) {
            BackBar(title: "Meetings", onBack: { _ = screenRecording.stepBack() }) {
                PillButton(title: "Show folder", symbol: "folder", tint: .secondary) {
                    Opener.revealInFinder(screenRecording.recordingsFolder)
                }
                .help("Open the folder recordings made on their own are saved in")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Screen recordings").font(.system(size: 15, weight: .semibold))
                Text("Saved in \(Formatting.abbreviatingHome(screenRecording.recordingsFolder.path, home: FileManager.default.homeDirectoryForCurrentUser.path)). A recording made during a meeting is saved with that meeting.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Design.gutter)
            .padding(.bottom, 8)

            if screenRecording.items.isEmpty {
                if screenRecording.isLoadingItems {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyStateView(
                        symbol: "film.stack",
                        title: "No screen recordings yet",
                        message: "Choose Record screen… on the Meetings tab, or press the shortcut from any app."
                    )
                }
            } else {
                list
            }
        }
    }

    private var list: some View {
        ScrollView {
            // Lazy: a row reads the length of its file when it appears, so a long list is not read in full.
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(MeetingHistory.groups(screenRecording.items, startedAt: \.startedAt), id: \.day) { group in
                    LazyVStack(alignment: .leading, spacing: 2) {
                        Text(group.title.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .kerning(0.4)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 2)
                        ForEach(group.items) { item in
                            ScreenRecordingRow(item: item)
                        }
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 10)
        }
    }
}

/// One recording: its name, when it was made, how long and how big, and what can be done with it.
private struct ScreenRecordingRow: View {
    let item: ScreenRecordingItem
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                Text(item.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(item.isMissing ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                IconButton(symbol: "play.rectangle", help: "Open") { screenRecording.open(item) }
                    .disabled(item.isMissing)
                IconButton(symbol: "folder", help: "Show in Finder") { screenRecording.reveal(item) }
                    .disabled(item.isMissing)
                IconButton(symbol: "doc.on.doc", help: "Copy the file, to paste it into a chat or a mail") { screenRecording.copy(item) }
                    .disabled(item.isMissing)
                ConfirmButton(
                    symbol: "trash",
                    confirmTitle: "Delete",
                    help: item.owner == nil ? "Move to the Trash" : "Move to the Trash. The meeting keeps its transcript."
                ) {
                    screenRecording.delete(item)
                }
            }
            .opacity(item.isMissing ? 0.85 : 1)
            Text(item.detailLine(duration: screenRecording.duration(of: item)))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
            if let owner = item.owner {
                Button {
                    screenRecording.openMeeting(of: item)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 9, weight: .semibold))
                        Text("In meeting").foregroundStyle(Color.secondary)
                        Text(owner.title).lineLimit(1).truncationMode(.tail)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Open this meeting")
            }
            if let note = screenRecording.rowNotes[item.id] ?? item.endNote ?? micNote {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(Design.amberText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .hoverHighlight()
        .contextMenu {
            Button("Open") { screenRecording.open(item) }.disabled(item.isMissing)
            Button("Show in Finder") { screenRecording.reveal(item) }.disabled(item.isMissing)
            Button("Copy") { screenRecording.copy(item) }.disabled(item.isMissing)
        }
        .task { await screenRecording.loadDuration(of: item) }
        .accessibilityElement(children: .contain)
    }

    /// For a recording a meeting's document describes: the microphone that was not heard.
    private var micNote: String? {
        switch item.microphone {
        case .notAllowed: "Your microphone was not recorded: macOS did not allow it."
        case .nothingArrived: "Your microphone was on, but no sound came from it."
        default: nil
        }
    }
}
