import AppKit
import SwiftUI
import TaskBarCore

/// Settings › Screen recording: where recordings are saved and how they are made.
struct ScreenRecordingSettingsSection: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(ScreenRecordingViewModel.self) private var screenRecording
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var settings = settings
        SettingsSection("Screen recording") {
            folderRow

            VStack(alignment: .leading, spacing: 3) {
                choiceRow("Detail") {
                    SegmentedControl(
                        options: [(value: ScreenRecordingOptions.Detail.sharp, label: "Sharp"), (value: .compact, label: "Compact")],
                        selection: $settings.screenRecordingDetail
                    )
                }
                Text("Sharp keeps the display's own pixels, up to \(String(RecordingPixelRule.maximumLongEdge)) on the long side, so small text stays crisp.").settingsCaption()
                Text("Compact keeps one pixel per point: about a quarter of the pixels on a Retina display.").settingsCaption()
            }

            VStack(alignment: .leading, spacing: 3) {
                choiceRow("Format") {
                    SegmentedControl(
                        options: [(value: ScreenRecordingOptions.Codec.h264, label: "H.264"), (value: .hevc, label: "HEVC")],
                        selection: $settings.screenRecordingCodec
                    )
                }
                Text("H.264 plays everywhere.").settingsCaption()
                Text("HEVC makes smaller files, for players that have it.").settingsCaption()
            }

            VStack(alignment: .leading, spacing: 3) {
                choiceRow("Frame rate") {
                    SegmentedControl(
                        options: ScreenRecordingPreferences.frameRates.map { (value: $0, label: "\($0)") },
                        selection: $settings.screenRecordingFrameRate
                    )
                }
                Text("15 makes smaller files and takes less work, for slides and calls.").settingsCaption()
            }

            ToggleRow("Show the pointer", isOn: $settings.screenRecordingShowsPointer)

            VStack(alignment: .leading, spacing: 3) {
                choiceRow("Count down before recording") {
                    SegmentedControl(
                        options: RecordingCountdown.allCases.map { (value: $0, label: $0.label) },
                        selection: $settings.screenRecordingCountdown
                    )
                }
                Text(RecordingCountdown.settingsCaption).settingsCaption()
            }

            VStack(alignment: .leading, spacing: 3) {
                ToggleRow("Show TaskBar's own windows in recordings", isOn: $settings.screenRecordingIncludesOwnWindows)
                Text("The popover and the meeting panel are left out of display and region recordings unless this is on.").settingsCaption()
            }

            VStack(alignment: .leading, spacing: 3) {
                ToggleRow("Show the file in Finder when a recording ends", isOn: $settings.screenRecordingRevealsInFinder)
                Text("Not for a recording made during a meeting: that one is listed in the meeting.").settingsCaption()
            }

            Text("A display or region recording carries everything this Mac plays except TaskBar's own sounds. A window recording carries only the sound of the app that owns the window. Your microphone is added to either when it is on in the picker.")
                .settingsCaption()
        }
    }

    /// A title on the left and a control on the right.
    private func choiceRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title).font(.system(size: 12.5))
            Spacer()
            control()
        }
    }

    // MARK: Folder

    private var folderRow: some View {
        let folder = screenRecording.recordingsFolder
        let isCustom = !settings.screenRecordingsFolderPath.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Save recordings in").font(.system(size: 12.5))
                Spacer(minLength: 8)
                Text(Formatting.abbreviatingHome(folder.path, home: FileManager.default.homeDirectoryForCurrentUser.path))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(folder.path)
            }
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if isCustom {
                    PillButton(title: "Use default", tint: .secondary) { setFolder(nil) }
                }
                PillButton(title: "Change…", symbol: "folder", tint: .secondary, action: chooseFolder)
                PillButton(title: "Show in Finder", symbol: "arrow.up.forward.app", tint: .secondary) {
                    Opener.revealInFinder(folder)
                }
            }
            Text("A recording made during a meeting is saved in that meeting's folder instead.").settingsCaption()
        }
    }

    private func chooseFolder() {
        Task {
            let url = await appState.holdingOpen { () -> URL? in
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.canCreateDirectories = true
                panel.allowsMultipleSelection = false
                panel.prompt = "Choose"
                panel.message = "Choose where TaskBar saves screen recordings."
                panel.directoryURL = screenRecording.recordingsFolder.deletingLastPathComponent()
                return panel.runModal() == .OK ? panel.url : nil
            }
            if let url { setFolder(url) }
        }
    }

    private func setFolder(_ url: URL?) {
        settings.screenRecordingsFolderPath = url?.path ?? ""
    }
}
