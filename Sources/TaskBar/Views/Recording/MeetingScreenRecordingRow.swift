import SwiftUI
import TaskBarCore

/// A screen recording on a meeting's own screen: what it is, how long and how big, and Open and
/// Show in Finder. A file that is gone is said to be gone, plainly; it is not an error.
struct MeetingScreenRecordingRow: View {
    let item: ScreenRecordingItem
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "film")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(item.isMissing ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(["Screen recording", item.detailLine(duration: screenRecording.duration(of: item))].joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                if let note = item.endNote ?? micNote {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(Design.amberText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            IconButton(symbol: "play.rectangle", help: "Open the recording") { screenRecording.open(item) }
                .disabled(item.isMissing)
            IconButton(symbol: "folder", help: "Show the recording in Finder") { screenRecording.reveal(item) }
                .disabled(item.isMissing)
        }
        .meetingCard()
        .task { await screenRecording.loadDuration(of: item) }
        .accessibilityElement(children: .contain)
    }

    private var micNote: String? {
        switch item.microphone {
        case .notAllowed: "Your microphone was not recorded: macOS did not allow it."
        case .nothingArrived: "Your microphone was on, but no sound came from it."
        default: nil
        }
    }
}
