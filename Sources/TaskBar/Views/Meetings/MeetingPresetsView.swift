import AppKit
import SwiftUI
import TaskBarCore

/// The presets, as a drill-in of the Meetings tab: the list, and a preset opened to edit.
struct MeetingPresetsView: View {
    @Environment(MeetingsViewModel.self) private var meetings

    var body: some View {
        Group {
            if let id = meetings.editingPresetID {
                MeetingPresetEditor(presetID: id)
                    .id(id)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                list
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.16), value: meetings.editingPresetID)
    }

    private var list: some View {
        VStack(spacing: 0) {
            BackBar(title: "Meetings", onBack: { _ = meetings.stepBack() }) {
                PillButton(title: "New preset", symbol: "plus", isProminent: true) { meetings.newPreset() }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Presets").font(.system(size: 15, weight: .semibold))
                Text("Standing instructions for a kind of meeting. Pick one when you start recording.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Design.gutter)
            .padding(.bottom, 8)

            if meetings.presets.isEmpty {
                EmptyStateView(
                    symbol: "slider.horizontal.3",
                    title: "No presets yet",
                    message: "A preset holds your name and role, a glossary of the terms the transcript gets wrong, and instructions that apply to every meeting you start with it, such as a client call or a 1:1."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(meetings.presets) { preset in
                            PresetRow(preset: preset)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 8)
                }
            }
        }
    }
}

private struct PresetRow: View {
    let preset: MeetingPreset
    @Environment(MeetingsViewModel.self) private var meetings
    /// "Delete…" in the context menu was chosen, and the row asks before it deletes.
    @State private var isConfirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(preset.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                if let language = preset.language { Chip(text: language.shortLabel) }
                if preset.allowsWebSearch { Chip(text: "WEB", tint: .blue) }
                if preset.answersQuestionsAutomatically { Chip(text: "AUTO") }
                if preset.recordsScreen { Chip(text: "SCREEN") }
                Spacer(minLength: 4)
                if !preset.files.isEmpty {
                    Label("\(preset.files.count)", systemImage: "paperclip")
                        .labelStyle(CompactLabelStyle())
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            let summary = preset.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            if !summary.isEmpty {
                Text(summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            // A preset takes its stored files with it, so this asks, as every other delete does.
            if isConfirmingDelete {
                InlineConfirmBar(
                    message: "Delete “\(preset.displayName)” and the copies of its files?",
                    confirmTitle: "Delete",
                    onConfirm: { meetings.removePreset(preset.id) },
                    onCancel: { isConfirmingDelete = false }
                )
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { meetings.editPreset(preset.id) }
        .hoverHighlight()
        .contextMenu {
            Button("Edit") { meetings.editPreset(preset.id) }
            Button("Delete…", role: .destructive) { isConfirmingDelete = true }
        }
        .accessibilityElement(children: isConfirmingDelete ? .contain : .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// One preset opened for editing. Changes are saved as they are made, once there is anything to
/// keep, so leaving by Back or Escape never loses work.
private struct MeetingPresetEditor: View {
    let presetID: UUID

    @Environment(MeetingsViewModel.self) private var meetings
    @Environment(AppState.self) private var appState
    @State private var draft: MeetingPreset

    init(presetID: UUID) {
        self.presetID = presetID
        _draft = State(initialValue: MeetingPreset(id: presetID))
    }

    var body: some View {
        VStack(spacing: 0) {
            BackBar(title: "Presets", onBack: { _ = meetings.stepBack() }) {
                if meetings.presets.contains(where: { $0.id == presetID }) {
                    ConfirmButton(symbol: "trash", confirmTitle: "Delete", help: "Delete this preset") {
                        meetings.removePreset(presetID)
                    }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    LabeledFormField(label: "Name", prompt: "Client call", text: $draft.name, voiceID: voiceID("name"))
                    LabeledFormField(
                        label: "Instructions",
                        prompt: "Who you are in this meeting, what it is for, and what you want from the assistant",
                        text: $draft.instructions,
                        lines: 3...8,
                        voiceID: voiceID("instructions"),
                        tidyUp: .meetingContext
                    )
                    LabeledFormField(
                        label: "Answer style",
                        prompt: "Optional. By default answers are one or two short sentences you can say out loud. Say what you want instead, such as “always three short bullets”, “more formal and a bit longer” or “start with the number, then the reason”",
                        text: $draft.answerStyle,
                        lines: 2...5,
                        voiceID: voiceID("answer-style"),
                        tidyUp: .meetingContext
                    )
                    // No dictation in the glossary: it holds the terms the recogniser gets wrong.
                    LabeledFormField(
                        label: "Glossary",
                        prompt: "Terms the transcript gets wrong, one per line: Kubernetes, pull request, rollback. Add \"term: meaning\" if it helps.",
                        text: $draft.glossary,
                        lines: 2...6
                    )
                    HStack(alignment: .top, spacing: 8) {
                        LabeledFormField(label: "Your name", prompt: "Rafael", text: $draft.userName, voiceID: voiceID("user-name"))
                        LabeledFormField(label: "Your role", prompt: "Product lead", text: $draft.userRole, voiceID: voiceID("user-role"))
                    }
                    HStack {
                        Text("Default language").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        Spacer()
                        SegmentedControl(
                            options: [(value: MeetingLanguage?.none, label: "None")]
                                + MeetingLanguage.allCases.map { (value: Optional($0), label: $0.shortLabel) },
                            selection: $draft.language
                        )
                    }
                    LabeledFormField(
                        label: "Other side",
                        prompt: "Name or company, shown instead of “Them”",
                        text: Binding(get: { draft.otherPartyName ?? "" }, set: { draft.otherPartyName = $0.isEmpty ? nil : $0 }),
                        voiceID: voiceID("other-side")
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Live model").font(.system(size: 11.5)).foregroundStyle(.secondary)
                            Spacer()
                            MeetingModelPicker(selection: $draft.model, unsetTitle: "Default from Settings")
                        }
                        Text("Answers during meetings started with this preset use it. Leave it on the default to follow Settings.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(isOn: $draft.allowsWebSearch) {
                            Text("Allow web search").font(.system(size: 12.5))
                        }
                        .toggleStyle(SwitchToggleStyle())
                        Text("Off unless you turn it on. The assistant can then look things up on the web while it answers.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(isOn: $draft.answersQuestionsAutomatically) {
                            Text("Answer questions automatically").font(.system(size: 12.5))
                        }
                        .toggleStyle(SwitchToggleStyle())
                        Text("Off unless you turn it on. Meetings with this preset start by answering the other side's questions by themselves, with the live model, so each question uses your Claude usage.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(isOn: $draft.recordsScreen) {
                            Text(MeetingScreenStart.switchTitle).font(.system(size: 12.5))
                        }
                        .toggleStyle(SwitchToggleStyle())
                        Text("Off unless you turn it on. Start opens the picker first, and choosing starts the meeting and a screen recording together. Nothing is recorded without a choice there.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    files
                }
                .padding(.horizontal, Design.gutter)
                .padding(.top, 4)
                .padding(.bottom, 14)
            }
        }
        .onAppear(perform: load)
        .onChange(of: draft) { save() }
    }

    /// The id of one of this preset's fields for `TextAssistant`: unique, and the same every time.
    private func voiceID(_ field: String) -> String { "preset-\(presetID.uuidString)-\(field)" }

    private var files: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Files").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                PillButton(title: "Add…", symbol: "plus", tint: .secondary, action: chooseFiles)
            }
            if draft.files.isEmpty {
                Text("Material every meeting with this preset starts with, such as a price list or a brief.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(draft.files, id: \.storedPath) { file in
                HStack(spacing: 6) {
                    Image(systemName: "doc").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    Text(file.name).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button {
                        meetings.removePresetFile(file)
                        draft.files.removeAll { $0 == file }
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Remove \(file.name)")
                }
            }
        }
    }

    private func load() {
        if let saved = meetings.presets.first(where: { $0.id == presetID }) { draft = saved }
    }

    /// Saves once the preset has something in it. A new preset nobody typed into leaves no trace.
    private func save() {
        guard !draft.isBlank else { return }
        meetings.savePreset(draft)
    }

    private func chooseFiles() {
        Task {
            let urls = await appState.holdingOpen { () -> [URL] in
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = true
                panel.prompt = "Add"
                panel.message = "Choose files every meeting with this preset should start with."
                return panel.runModal() == .OK ? panel.urls : []
            }
            draft.files.append(contentsOf: meetings.storePresetFiles(urls, for: presetID))
        }
    }
}

extension MeetingPreset {
    /// What menus and lists call the preset.
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled preset" : trimmed
    }

    /// Nothing has been entered: a new preset opened and left alone.
    var isBlank: Bool {
        [name, instructions, answerStyle, glossary, userName, userRole, otherPartyName ?? ""]
            .allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && files.isEmpty && language == nil && !allowsWebSearch && !answersQuestionsAutomatically && !recordsScreen && model == nil
    }
}
