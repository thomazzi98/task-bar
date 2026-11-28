import AppKit
import SwiftUI
import TaskBarCore

/// The setup of the next meeting: title, preset and language, and, expanded, the other party, some
/// context and files. Nothing on it is required.
struct MeetingSetupForm: View {
    let isExpanded: Bool
    var titleIsFocused: FocusState<Bool>.Binding
    /// Return in the title: start, with whatever is filled in.
    let onSubmit: () -> Void

    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        @Bindable var meetings = meetings
        VStack(alignment: .leading, spacing: 9) {
            TextField("Meeting title", text: $meetings.draft.title)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(titleIsFocused)
                .meetingFieldBox()
                .onSubmit(onSubmit)
                .accessibilityLabel("Meeting title")

            ContinuationChip()

            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Text("Preset").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    SetupPresetMenu()
                }
                if isExpanded {
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        Text("Continues from").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        ContinuesFromMenu()
                    }
                } else {
                    Spacer(minLength: 0)
                }
            }

            LanguageAndModelRow(language: $meetings.draft.language)

            if isExpanded {
                LabeledFormField(
                    label: "Other party",
                    prompt: "Name or company, shown instead of “Them”",
                    text: $meetings.draft.otherParty
                )
                LabeledFormField(
                    label: "Context",
                    prompt: "Anything Claude should know about this meeting",
                    text: $meetings.draft.extraContext,
                    lines: 2...5
                )
                LabeledFormField(
                    label: "Answer style",
                    prompt: "Optional. Answers are short enough to say out loud by default; describe what you want instead, such as “three short bullets”",
                    text: $meetings.draft.answerStyle,
                    lines: 1...3
                )
                MeetingFilesField()
            }
        }
    }
}

/// The language of the next meeting, and beside it the model that answers during it as a quiet,
/// smaller control: the model is chosen rarely, the language every time.
struct LanguageAndModelRow: View {
    @Binding var language: MeetingLanguage
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        @Bindable var meetings = meetings
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Text("Language").font(.system(size: 11.5)).foregroundStyle(.secondary)
                SegmentedControl(
                    options: MeetingLanguage.allCases.map { (value: $0, label: $0.shortLabel) },
                    selection: $language
                )
            }
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                Text("Live model").font(.system(size: 11)).foregroundStyle(.tertiary)
                MeetingModelPicker(selection: $meetings.draftModel)
            }
            .help("The model that answers during this meeting. Settings has the default.")
        }
    }
}

/// "Continues: Weekly sync", the earlier meeting this one carries on from, with a way to drop it.
/// Nothing when the draft continues no meeting.
struct ContinuationChip: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        if let reference = meetings.draft.continuesFrom {
            HStack(spacing: 5) {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 9.5, weight: .semibold))
                Text("Continues: \(reference.title)")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Button {
                    meetings.setContinuation(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).opacity(0.65)
                }
                .buttonStyle(.plain)
                .help("Start without the earlier meeting")
                .accessibilityLabel("Remove the earlier meeting")
            }
            .foregroundStyle(Color.accentColor)
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
            .help("Its summary and transcript are copied into this meeting, and the assistant knows it as background")
        }
    }
}

/// The earlier meeting this one continues, chosen from the recent ones. "None" is the default.
private struct ContinuesFromMenu: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        let current = meetings.draft.continuesFrom
        Menu {
            Toggle("None", isOn: Binding(get: { current == nil }, set: { _ in meetings.setContinuation(nil) }))
            if !meetings.continuableMeetings.isEmpty { Divider() }
            ForEach(meetings.continuableMeetings) { entry in
                Toggle(
                    "\(entry.meeting.displayTitle) · \(entry.meeting.startedAt.formatted(.dateTime.day().month(.abbreviated)))",
                    isOn: Binding(
                        get: { current?.id == entry.meeting.id },
                        set: { _ in meetings.setContinuation(entry) }
                    )
                )
            }
        } label: {
            HStack(spacing: 3) {
                Text(current?.title ?? "None")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .frame(maxWidth: 220, alignment: .leading)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
        }
        .plainMenu()
        .accessibilityLabel("Continues from")
        .accessibilityValue(current?.title ?? "None")
    }
}

/// A caption over a text field, single line or growing to a few.
struct LabeledFormField: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var lines: ClosedRange<Int> = 1...1

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary)
            TextField(prompt, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .lineLimit(lines)
                .meetingFieldBox()
        }
    }
}

/// The preset the meeting starts with, chosen from the saved ones. "None" is a valid choice, and
/// the presets are managed from here.
private struct SetupPresetMenu: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        Menu {
            Button("None") { meetings.selectPreset(nil) }
            if !meetings.presets.isEmpty { Divider() }
            ForEach(meetings.presets) { preset in
                Button(preset.name.isEmpty ? "Untitled preset" : preset.name) { meetings.selectPreset(preset.id) }
            }
            Divider()
            Button("Manage presets…") { meetings.managePresets() }
        } label: {
            HStack(spacing: 3) {
                Text(meetings.selectedPreset.map { $0.name.isEmpty ? "Untitled preset" : $0.name } ?? "None")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
        }
        .plainMenu()
        .accessibilityLabel("Preset")
    }
}

/// Files for the meeting, dropped on the field or picked with `Add…`. They are copied into the
/// meeting's folder when it starts, so Claude can read them.
private struct MeetingFilesField: View {
    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(AppState.self) private var appState
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Files").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                PillButton(title: "Add…", symbol: "plus", tint: .secondary, action: chooseFiles)
            }
            VStack(alignment: .leading, spacing: 4) {
                if meetings.draft.files.isEmpty {
                    Text("Drop files here, such as an agenda or a proposal")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 6)
                }
                ForEach(meetings.draft.files, id: \.self) { url in
                    HStack(spacing: 6) {
                        Image(systemName: "doc").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        Text(url.lastPathComponent)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Button {
                            meetings.draft.files.removeAll { $0 == url }
                        } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(url.lastPathComponent)")
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color.primary.opacity(0.15),
                        style: StrokeStyle(lineWidth: 1, dash: meetings.draft.files.isEmpty ? [4, 3] : [])
                    )
            )
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(\.isRegularFile)
                meetings.addDraftFiles(files)
                return !files.isEmpty
            } isTargeted: { isDropTargeted = $0 }
        }
    }

    private func chooseFiles() {
        Task {
            let urls = await appState.holdingOpen { () -> [URL] in
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = true
                panel.prompt = "Add"
                panel.message = "Choose files Claude should know about for this meeting."
                return panel.runModal() == .OK ? panel.urls : []
            }
            meetings.addDraftFiles(urls)
        }
    }
}

extension URL {
    /// A file, not a folder: the only thing the meeting's context can hold.
    var isRegularFile: Bool {
        (try? resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
}
