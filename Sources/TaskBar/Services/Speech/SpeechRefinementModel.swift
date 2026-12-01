import Foundation
import Observation
import TaskBarCore

/// What Settings shows about Whisper, and what meetings and dictation ask before using it: whether
/// `whisper-server` and a model are on this Mac, the model's download, and the one service that
/// runs the server.
///
/// It looks at the disk when asked (`refresh()`), never on a timer, so an idle app does nothing for
/// it.
@MainActor
@Observable
final class SpeechRefinementModel {
    enum Download: Equatable {
        case idle
        case downloading(received: Int64, total: Int64?)
        case failed(String)
    }

    private(set) var availability: WhisperAvailability = .missingBoth
    private(set) var download = Download.idle
    /// Why the last program or file the person chose was not taken, or why the one chosen earlier is
    /// not used, in plain words. Nil when there is nothing to say.
    private(set) var serverProblem: String?
    private(set) var modelProblem: String?
    /// The chosen program is being asked for its help text, which takes a moment.
    private(set) var isCheckingServer = false

    /// The one service behind meetings and dictation.
    @ObservationIgnored let service: WhisperService
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private var downloader: WhisperModelDownloader?
    /// The calls about dictations that have been made and not finished, so that the next waits for
    /// them: "a dictation began" and "it ended" are made in that order on the main actor and must
    /// reach the service in it, which separate tasks would not guarantee.
    @ObservationIgnored private var dictationCalls: Task<Void, Never>?

    init(settings: SettingsStore, paths: AppPaths, service: WhisperService = WhisperService()) {
        self.settings = settings
        self.paths = paths
        self.service = service
        refresh()
    }

    /// The setting, and it can run: what the person asked for and what is possible.
    var isActive: Bool { settings.improvesTextWithWhisper && availability.isReady }

    var isDownloading: Bool {
        if case .downloading = download { return true }
        return false
    }

    var modelsDirectory: URL { paths.modelsDirectory }

    /// The model file the downloader writes, which `refresh()` then finds.
    var downloadDestination: URL { paths.modelsDirectory.appendingPathComponent(WhisperModelDownload.fileName) }

    /// Looks for the binary and the model again.
    func refresh() {
        availability = WhisperAvailability(
            server: WhisperLocator.locateServer(customPath: settings.whisperServerPath),
            model: WhisperLocator.locateModel(customPath: settings.whisperModelPath, modelsDirectory: paths.modelsDirectory)
        )
        // A file chosen earlier that is not a model any more (replaced, or chosen before this was
        // checked) is not used, and the row says why instead of only that no model was found.
        if rejectedModelChoice == nil {
            let stored = settings.whisperModelPath.trimmingCharacters(in: .whitespacesAndNewlines)
            modelProblem = stored.isEmpty ? nil : Self.problem(
                with: WhisperModelFormat.inspect(fileAt: URL(fileURLWithPath: (stored as NSString).expandingTildeInPath)),
                chosenEarlier: true
            )
        }
    }

    /// Set while the last choice was refused, so that `refresh()` does not wipe the reason.
    @ObservationIgnored private var rejectedModelChoice: String?

    // MARK: Choosing files

    /// Takes a model the person chose, if it is one: the file must be readable and start with the
    /// marker whisper.cpp models start with. Otherwise nothing is stored and `modelProblem` says why.
    func chooseModelFile(_ url: URL) {
        if let problem = Self.problem(withModelAt: url) {
            rejectedModelChoice = problem
            modelProblem = problem
            return
        }
        rejectedModelChoice = nil
        settings.whisperModelPath = url.path
        refresh()
    }

    /// Goes back to the model TaskBar downloads or finds on its own.
    func useAutomaticModel() {
        rejectedModelChoice = nil
        settings.whisperModelPath = ""
        refresh()
    }

    /// Takes a program the person chose, if it answers like `whisper-server`: it is run once with
    /// `--help` (it answers and exits, without loading anything) and its answer is read. Otherwise
    /// nothing is stored and `serverProblem` says why.
    func chooseServerProgram(_ url: URL) async {
        isCheckingServer = true
        serverProblem = nil
        defer { isCheckingServer = false }
        if let problem = await Self.problem(withServerAt: url) {
            serverProblem = problem
            return
        }
        settings.whisperServerPath = url.path
        refresh()
    }

    /// Why `url` is not `whisper-server`, or nil when it answers like it. The program is run once, with
    /// `--help`.
    nonisolated static func problem(withServerAt url: URL) async -> String? {
        let answer: ProcessOutput
        do {
            answer = try await ProcessRunner.run(
                executable: url, arguments: WhisperServerCheck.arguments, timeout: WhisperServerCheck.timeout
            )
        } catch {
            return "That file could not be run. Choose the whisper-server program itself."
        }
        let text = String(decoding: answer.standardOutput + answer.standardError, as: UTF8.self)
        guard !answer.timedOut, WhisperServerCheck.looksLikeWhisperServer(helpOutput: text) else {
            return "That program did not answer like whisper-server when asked for its help, so it was not used. Choose the whisper-server program from whisper.cpp."
        }
        return nil
    }

    /// Why `url` is not a model, or nil when it is one.
    nonisolated static func problem(withModelAt url: URL) -> String? {
        problem(with: WhisperModelFormat.inspect(fileAt: url), chosenEarlier: false)
    }

    func useAutomaticServer() {
        serverProblem = nil
        settings.whisperServerPath = ""
        refresh()
    }

    private nonisolated static func problem(with inspection: WhisperModelFormat.Inspection, chosenEarlier: Bool) -> String? {
        let subject = chosenEarlier ? "The model file chosen earlier" : "That file"
        switch inspection {
        case .model: return nil
        case .notAModel:
            return "\(subject) is not a whisper.cpp model: it does not start with the marker those files have. A model is a .bin file from the whisper.cpp project."
        case .unreadable:
            return "\(subject) cannot be read."
        }
    }

    // MARK: Using it

    /// The second pass for a meeting about to start, or nil when the setting is off or Whisper is not
    /// all there. Looked at again here, because files come and go.
    func meetingRefiner() -> (any SpeechRefining)? {
        refresh()
        guard settings.improvesTextWithWhisper, case .ready(let server, let model) = availability else { return nil }
        return WhisperRefiner(service: service, server: server, model: model)
    }

    /// The files dictation would use, or nil when it should not.
    func dictationFiles() -> (server: URL, model: URL)? {
        refresh()
        guard settings.improvesTextWithWhisper, case .ready(let server, let model) = availability else { return nil }
        return (server, model)
    }

    /// A dictation begins with the files `dictationFiles()` gave: the server starts while the person speaks.
    func dictationBegan(with files: (server: URL, model: URL)) {
        enqueueDictationCall { await $0.warmForDictation(server: files.server, model: files.model) }
    }

    /// A dictation is over, however it ended: the server, if one warmed it, may stop after its linger.
    /// Safe to call for a dictation that did not use Whisper.
    func dictationEnded() {
        enqueueDictationCall { await $0.dictationEnded() }
    }

    private func enqueueDictationCall(_ call: @escaping @Sendable (WhisperService) async -> Void) {
        let service = service
        let previous = dictationCalls
        dictationCalls = Task {
            await previous?.value
            await call(service)
        }
    }

    // MARK: Download

    /// Starts the download of the model. Only ever from the Download button.
    func startDownload() {
        guard downloader == nil, availability.needsModel else { return }
        download = .downloading(received: 0, total: nil)
        let downloader = WhisperModelDownloader(destination: downloadDestination) { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        self.downloader = downloader
        downloader.start()
    }

    func cancelDownload() {
        downloader?.cancel()
    }

    private func handle(_ event: WhisperModelDownloader.Event) {
        switch event {
        case .progress(let received, let total):
            if downloader != nil { download = .downloading(received: received, total: total) }
        case .finished:
            downloader = nil
            download = .idle
            refresh()
        case .cancelled:
            downloader = nil
            download = .idle
        case .failed(let reason):
            downloader = nil
            download = .failed(reason)
        }
    }

    /// For the app quitting: the download stops and the server goes.
    func shutdown() {
        downloader?.cancel()
        service.terminateNow()
    }
}
