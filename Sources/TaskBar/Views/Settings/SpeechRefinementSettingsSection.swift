import AppKit
import SwiftUI
import TaskBarCore

/// Settings › Speech: Whisper as a second pass over finished speech. It says what is missing and how
/// to get it, and never downloads anything until Download is pressed.
struct SpeechRefinementSettingsSection: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(SpeechRefinementModel.self) private var speech
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var settings = settings
        SettingsSection("Speech") {
            let toggle = speech.availability.switchState(stored: settings.improvesTextWithWhisper)
            VStack(alignment: .leading, spacing: 3) {
                ToggleRow("Improve finished text with Whisper", isOn: $settings.improvesTextWithWhisper)
                    .disabled(!toggle.isEnabled)
                if let caption = toggle.caption {
                    Text(caption).settingsCaption()
                }
            }

            serverRow
            modelRow

            Text("Runs on this Mac and sends nothing anywhere. While it runs, the server listens only on this Mac (127.0.0.1), on a port picked when it starts, so only programs on this Mac can reach it. It uses about 800 MB of memory and the graphics processor from the moment a meeting starts recording or you start dictating. It stops when the meeting ends, five minutes after a meeting is paused, or a minute after you stop dictating, and starts again when it is needed. The improved text arrives a few seconds after each sentence is finished, and a second or two after you stop dictating. What you see while you speak is still Apple's.")
                .settingsCaption()
        }
        .onAppear { speech.refresh() }
    }

    // MARK: whisper-server

    private var serverRow: some View {
        let isCustom = !settings.whisperServerPath.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 6) {
                statusSymbol(isReady: !speech.availability.needsServer)
                VStack(alignment: .leading, spacing: 0) {
                    Text("whisper-server").font(.system(size: 11.5, weight: .medium))
                    Text(serverDetail).settingsCaption()
                }
            }
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if isCustom {
                    PillButton(title: "Use automatic", tint: .secondary) { speech.useAutomaticServer() }
                }
                if speech.availability.needsServer {
                    PillButton(title: "Copy install command", symbol: "doc.on.doc", tint: .secondary) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(WhisperAvailability.installCommand, forType: .string)
                    }
                }
                if speech.isCheckingServer {
                    Text("Checking…").settingsCaption()
                } else {
                    PillButton(title: "Choose…", symbol: "folder", tint: .secondary) { chooseServer() }
                }
            }
            if let problem = speech.serverProblem {
                Text(problem).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var serverDetail: String {
        if case .ready(let server, _) = speech.availability { return abbreviated(server) }
        if case .missingModel = speech.availability, let found = WhisperLocator.locateServer(customPath: settings.whisperServerPath) {
            return abbreviated(found)
        }
        return "Not found. Install it with `\(WhisperAvailability.installCommand)`, or choose a copy you have."
    }

    // MARK: Model

    private var modelRow: some View {
        let isCustom = !settings.whisperModelPath.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 6) {
                statusSymbol(isReady: !speech.availability.needsModel)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Speech model").font(.system(size: 11.5, weight: .medium))
                    Text(modelDetail).settingsCaption()
                }
            }

            switch speech.download {
            case .downloading(let received, let total):
                downloadProgress(received: received, total: total)
            case .failed(let reason):
                Text(reason).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            case .idle:
                EmptyView()
            }
            if let problem = speech.modelProblem {
                Text(problem).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }

            if speech.availability.needsModel, !speech.isDownloading {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Download comes from Hugging Face, starting at").settingsCaption()
                    Text(WhisperModelDownload.url.absoluteString)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Hugging Face hands the download on to its own storage servers, so the file arrives from their addresses, not this one.")
                        .settingsCaption()
                }
            }

            HStack(spacing: 6) {
                Spacer(minLength: 0)
                if isCustom {
                    PillButton(title: "Use automatic", tint: .secondary) { speech.useAutomaticModel() }
                }
                if speech.isDownloading {
                    PillButton(title: "Cancel", tint: .secondary) { speech.cancelDownload() }
                } else if speech.availability.needsModel {
                    PillButton(title: "Download \(WhisperModelDownload.sizeText)", symbol: "arrow.down.circle", isProminent: true) {
                        speech.startDownload()
                    }
                }
                if !speech.isDownloading {
                    PillButton(title: "Choose file…", symbol: "folder", tint: .secondary) { chooseModel() }
                }
            }
        }
    }

    private var modelDetail: String {
        if let model = WhisperLocator.locateModel(
            customPath: settings.whisperModelPath, modelsDirectory: speech.modelsDirectory
        ) {
            let size = (try? FileManager.default.attributesOfItem(atPath: model.path)[.size] as? Int64) ?? nil
            return abbreviated(model) + (size.map { " · " + Formatting.bytes(UInt64($0)) } ?? "")
        }
        return "Not on this Mac. TaskBar offers the large-v3-turbo model, \(WhisperModelDownload.sizeText), or you can choose one you have."
    }

    private func downloadProgress(received: Int64, total: Int64?) -> some View {
        let expected = total ?? WhisperModelDownload.expectedBytes
        let fraction = min(max(Double(received) / Double(max(expected, 1)), 0), 1)
        return VStack(alignment: .leading, spacing: 3) {
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
            Text("\(Formatting.bytes(UInt64(max(received, 0)))) of \(Formatting.bytes(UInt64(max(expected, 0))))")
                .settingsCaption()
        }
    }

    // MARK: Pieces

    private func statusSymbol(isReady: Bool) -> some View {
        Image(systemName: isReady ? "checkmark.circle.fill" : "minus.circle")
            .font(.system(size: 10.5))
            .foregroundStyle(isReady ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
            .padding(.top, 1.5)
    }

    private func abbreviated(_ url: URL) -> String {
        Formatting.abbreviatingHome(url.path, home: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    private func chooseServer() {
        Task {
            let url = await appState.holdingOpen { () -> URL? in
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = false
                panel.prompt = "Choose"
                panel.message = "Choose the whisper-server program."
                return panel.runModal() == .OK ? panel.url : nil
            }
            guard let url else { return }
            await speech.chooseServerProgram(url)
        }
    }

    private func chooseModel() {
        Task {
            let url = await appState.holdingOpen { () -> URL? in
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = false
                panel.prompt = "Choose"
                panel.message = "Choose a whisper.cpp model file (a .bin file)."
                return panel.runModal() == .OK ? panel.url : nil
            }
            guard let url else { return }
            speech.chooseModelFile(url)
        }
    }
}
