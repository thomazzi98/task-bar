import AppKit
import SwiftUI
import TaskBarCore

/// Settings › Meetings: how meetings are recorded, summarised and saved, and how the panel looks.
struct MeetingsSettingsSection: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var settings = settings
        SettingsSection("Meetings") {
            VStack(alignment: .leading, spacing: 3) {
                PickerRow("Recaps and summaries in", selection: $settings.meetingAnswerLanguage) {
                    ForEach(MeetingAnswerLanguage.allCases) { Text($0.label).tag($0) }
                }
                Text("What you say aloud always follows the call's language.").settingsCaption()
            }
            modelRow(
                "Live model", selection: $settings.meetingLiveModel,
                caption: "Used for answers during a meeting. Faster models answer sooner."
            )
            modelRow(
                "Summary and follow-up model", selection: $settings.meetingSummaryModel,
                caption: "Used for the summary and for questions after the meeting."
            )
            ToggleRow("Summarize when I stop", isOn: $settings.summarizesOnStop)
            ToggleRow("Start recording when the panel opens", isOn: $settings.startsRecordingWhenPanelOpens)
            VStack(alignment: .leading, spacing: 3) {
                ToggleRow(MeetingLabels.answerQuestionsAutomatically, isOn: $settings.answersQuestionsAutomatically)
                Text("Off by default. \(MeetingLabels.answerQuestionsAutomaticallyHelp) The panel's … menu switches it for one meeting.")
                    .settingsCaption()
            }

            folderRow
            PickerRow("Keep the panel on", selection: $settings.panelDisplayPreference) {
                ForEach(displayOptions, id: \.preference) { Text($0.label).tag($0.preference) }
            }
            ChoiceRow("Panel text size") {
                SegmentedControl(
                    options: PanelTextSize.allCases.map { (value: $0, label: $0.label) },
                    selection: $settings.panelTextSize
                )
            }
            ToggleRow("Show the timer in the menu bar", isOn: $settings.showsMeetingTimerInMenuBar)

            HStack {
                Text("Presets").font(.system(size: 12.5))
                Spacer()
                PillButton(title: "Manage presets…", symbol: "slider.horizontal.3", tint: .secondary) {
                    meetings.managePresets()
                }
            }
        }
    }

    private func modelRow(_ title: String, selection: Binding<MeetingModelChoice>, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            // Top-aligned, because the field for "Other…" opens under the menu.
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12.5))
                Spacer()
                MeetingModelPicker(selection: selection, style: .native).titled(title)
            }
            Text(caption).settingsCaption()
        }
    }

    // MARK: Folder

    private var folderRow: some View {
        let folder = meetings.meetingsRoot
        let isCustom = !settings.meetingsFolderPath.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Save meetings in").font(.system(size: 12.5))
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
                .disabled(!FileManager.default.fileExists(atPath: folder.path))
            }
            Text("Transcripts, summaries, answers and screenshots are saved here, and so are screen recordings made during a meeting. The meeting itself never writes audio. Meetings already saved stay in the old folder and stop appearing here.")
                .settingsCaption()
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
                panel.message = "Choose where TaskBar saves meetings. Each meeting gets a folder of its own."
                panel.directoryURL = meetings.meetingsRoot.deletingLastPathComponent()
                return panel.runModal() == .OK ? panel.url : nil
            }
            if let url { setFolder(url) }
        }
    }

    private func setFolder(_ url: URL?) {
        settings.meetingsFolderPath = url?.path ?? ""
        meetings.meetingsFolderChanged()
    }

    // MARK: Displays

    private struct DisplayOption {
        var preference: PanelDisplayPreference
        var label: String
    }

    /// Automatic, each connected display by name, and "where I leave it". A display chosen earlier
    /// and not connected now stays in the list, so the picker never shows a blank.
    private var displayOptions: [DisplayOption] {
        var options = [DisplayOption(preference: .automatic, label: "Automatic")]
        let displays = DisplayProbe.displays()
        options += displays.map { DisplayOption(preference: .display($0.id), label: $0.name) }
        if case .display(let id) = settings.panelDisplayPreference, !displays.contains(where: { $0.id == id }) {
            options.append(DisplayOption(preference: .display(id), label: "Saved display (not connected)"))
        }
        options.append(DisplayOption(preference: .whereILeftIt, label: "Where I leave it"))
        return options
    }
}

/// Settings › Shortcuts: the keys that work from any app, in two groups by when they are captured.
struct ShortcutsSettingsSection: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(ScreenRecordingViewModel.self) private var screenRecording

    var body: some View {
        @Bindable var settings = settings
        SettingsSection("Shortcuts") {
            groupTitle("Always on")
            ShortcutRow(title: "Show or hide TaskBar", combo: $settings.toggleShortcut, defaultCombo: .defaultToggle)
            ShortcutRow(title: "New note by voice", combo: $settings.voiceShortcut, defaultCombo: .defaultVoiceCapture)
            if screenRecording.isAvailable {
                ShortcutRow(
                    title: "Record or stop the screen", combo: $settings.screenRecordingShortcut,
                    defaultCombo: .defaultScreenRecording, isInUse: screenRecording.shortcutIsUnavailable
                )
            }
            if meetings.isAvailable {
                ForEach(MeetingShortcut.allCases.filter { !$0.isMeetingOnly }) { shortcut in
                    row(shortcut)
                }
            }
            if meetings.isAvailable || screenRecording.isAvailable {
                groupTitle("Only while recording").padding(.top, 4)
                if screenRecording.isAvailable {
                    ShortcutRow(
                        title: ScreenRecordingLabels.pauseShortcutTitle, combo: $settings.screenRecordingPauseShortcut,
                        defaultCombo: nil, isInUse: screenRecording.pauseShortcutIsUnavailable
                    )
                }
                if meetings.isAvailable {
                    ForEach(MeetingShortcut.allCases.filter(\.isMeetingOnly)) { shortcut in
                        row(shortcut)
                    }
                }
                Text(ScreenRecordingLabels.onlyWhileRecordingCaption(meetings: meetings.isAvailable, screen: screenRecording.isAvailable))
                    .settingsCaption()
            }
        }
    }

    private func row(_ shortcut: MeetingShortcut) -> some View {
        ShortcutRow(
            title: shortcut.title,
            combo: Binding(
                get: { settings.shortcut(for: shortcut) },
                set: { settings.setShortcut($0, for: shortcut) }
            ),
            defaultCombo: shortcut.defaultCombo,
            isInUse: meetings.unavailableShortcuts.contains(shortcut)
        )
    }

    private func groupTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

/// A title on the left and a control on the right, for controls that are not a picker or a switch.
private struct ChoiceRow<Control: View>: View {
    let title: String
    @ViewBuilder var control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        HStack {
            Text(title).font(.system(size: 12.5))
            Spacer()
            control
        }
    }
}
