import Darwin
import Foundation
import TaskBarCore

/// `--whisper-check`: everything the second pass needs from Whisper, without a window.
enum WhisperCommand: Sendable {
    case check(WhisperCheckOptions)
    /// Dictation rewritten by Whisper through the real assistant, with a file for a voice.
    case dictationCheck(file: URL, apple: String, term: String)
    /// The download of the model, from a URL of the developer's choosing into a folder of theirs, through
    /// the real downloader and its checks.
    case downloadCheck(source: URL, folder: URL)
    /// A flag that is ours but was given wrong, reported instead of falling through to the GUI.
    case usageError(String)

    static let flag = "--whisper-check"
    static let dictationFlag = "--whisper-dictation-check"
    static let downloadFlag = "--whisper-download-check"

    static func parse(_ name: String, options: [String]) -> WhisperCommand {
        func values(_ flag: String) -> [String] {
            options.indices.filter { options[$0] == flag && options.indices.contains($0 + 1) }.map { options[$0 + 1] }
        }
        func value(_ flag: String) -> String? {
            guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1) else { return nil }
            return options[index + 1]
        }
        if name == downloadFlag {
            guard let source = value("--from").flatMap(URL.init(string:)), let folder = value("--to") else {
                return .usageError("--whisper-download-check needs --from <url> and --to <folder>.")
            }
            return .downloadCheck(source: source, folder: URL(fileURLWithPath: folder, isDirectory: true))
        }
        if name == dictationFlag {
            guard let file = value("--file"), let apple = value("--apple"), let term = value("--expect") else {
                return .usageError("--whisper-dictation-check needs --file <audio-file>, --apple \"<what Apple wrote>\" and --expect \"<a term the audio has>\".")
            }
            return .dictationCheck(file: URL(fileURLWithPath: file), apple: apple, term: term)
        }
        var language = MeetingLanguage.portugueseBrazil
        if let text = value("--language") {
            guard let parsed = MeetingLanguage(rawValue: text) else {
                return .usageError("--language takes pt-BR or en-US, not \"\(text)\".")
            }
            language = parsed
        }
        return .check(WhisperCheckOptions(
            file: value("--file").map { URL(fileURLWithPath: $0) },
            language: language,
            prompt: value("--prompt"),
            diesAfterStart: options.contains("--die-after-start"),
            checksRestartRace: options.contains("--restart-race"),
            programsToVerify: values("--verify-server").map { URL(fileURLWithPath: $0) },
            filesToVerify: values("--verify-model").map { URL(fileURLWithPath: $0) }
        ))
    }
}

struct WhisperCheckOptions: Sendable {
    var file: URL?
    var language: MeetingLanguage
    var prompt: String?
    /// Kills this process, with SIGKILL, once the server is up: a crash of the app that no handler
    /// can answer. What is left of the server afterwards is checked from outside.
    var diesAfterStart: Bool
    /// Starts the server, stops it while it starts and starts it again at once, a few times: the second
    /// start must work, and one server only must be left.
    var checksRestartRace: Bool
    /// Programs and files to put through the checks Settings applies to what the person chooses, and
    /// to report on: whether each would be taken, and if not, what the row would say.
    var programsToVerify: [URL]
    var filesToVerify: [URL]
}

private struct WhisperCommandError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// The output of `--whisper-check`: it finds the binary and the model, starts the server, transcribes
/// a file, stops it, and confirms the port is closed and nothing of it is left.
@MainActor
enum WhisperReports {
    static func run(_ command: WhisperCommand) async throws {
        switch command {
        case .usageError(let message): throw WhisperCommandError(message)
        case .check(let options): try await check(options)
        case .dictationCheck(let file, let apple, let term):
            try await WhisperDictationCheck.run(file: file, apple: apple, expecting: term)
        case .downloadCheck(let source, let folder):
            try await WhisperDownloadCheck.run(source: source, folder: folder)
        }
    }

    private static func line(_ text: String) {
        print(text)
        fflush(stdout)
    }

    private static func check(_ options: WhisperCheckOptions) async throws {
        let live = AppPaths.live()
        let customServer = ProcessInfo.processInfo.environment[WhisperLocator.serverOverrideVariable] != nil
        let customModel = ProcessInfo.processInfo.environment[WhisperLocator.modelOverrideVariable] != nil
        let server = WhisperLocator.locateServer()
        let model = WhisperLocator.locateModel(modelsDirectory: live.modelsDirectory)
        let availability = WhisperAvailability(server: server, model: model)
        line("whisper-server: \(server?.path ?? "not found")\(customServer ? " (override)" : "")")
        let modelSize = model.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int64 }
        line("model:          \(model?.path ?? "not found")\(customModel ? " (override)" : "")\(modelSize.map { " (\(Formatting.bytes(UInt64($0))))" } ?? "")")
        guard case .ready(let serverURL, let modelURL) = availability else {
            throw WhisperCommandError(availability.missingText ?? "Whisper is not ready.")
        }
        // Information only: a stand-in server for a check need not answer --help.
        let answersHelp = await SpeechRefinementModel.problem(withServerAt: serverURL) == nil
        line("whisper-server answers --help like whisper-server: \(answersHelp ? "yes" : "no")")
        for program in options.programsToVerify {
            let problem = await SpeechRefinementModel.problem(withServerAt: program)
            line("choosing \(program.path) as whisper-server: \(problem.map { "refused (\($0))" } ?? "accepted")")
        }
        for file in options.filesToVerify {
            let problem = SpeechRefinementModel.problem(withModelAt: file)
            line("choosing \(file.path) as the model: \(problem.map { "refused (\($0))" } ?? "accepted")")
        }

        let before = await whisperProcesses(matching: modelURL.path)
        line("processes of this model before: \(before.count)")

        // What the folders a server could write to hold now, to see that it added nothing.
        let watched = temporaryFolders()
        let listingBefore = listing(of: watched)

        let whisper = WhisperServer(server: serverURL, model: modelURL)
        let started = ContinuousClock.now
        do {
            try await whisper.start()
        } catch {
            await whisper.stop()
            throw WhisperCommandError("the server did not start: \(error.localizedDescription)")
        }
        let startSeconds = seconds(ContinuousClock.now - started)
        guard let port = await whisper.currentPort, let pid = whisper.processIdentifier else {
            await whisper.stop()
            throw WhisperCommandError("the server started but its port or process id is unknown")
        }
        line(String(format: "started in %.2f s: pid %d, port %d", startSeconds, pid, port))
        line("listening on loopback: \(WhisperServer.isListening(port: port) ? "yes" : "NO")")
        for address in await listeningAddresses(pid: pid) { line("listening address: \(address)") }
        line("server memory after start: \(await residentMegabytes(pid: pid)) MB")

        if options.diesAfterStart {
            line("killing this process (SIGKILL) with the server up: pid \(pid), port \(port)")
            kill(getpid(), SIGKILL)
        }

        var failures: [String] = []
        if let file = options.file {
            let samples = try PCM16.samples(ofFileAt: file)
            let audioSeconds = Double(samples.count) / Double(PCM16.sampleRate)
            line(String(format: "audio: %.1f s from %@", audioSeconds, file.lastPathComponent))
            var texts: [String] = []
            var total = 0.0
            for range in SpeechChunker.ranges(of: samples, maximumSeconds: SegmentAudio.pieceSeconds) {
                let piece = Array(samples[range])
                let requestStarted = ContinuousClock.now
                do {
                    let text = try await whisper.transcribe(WhisperServerProtocol.Request(
                        wav: WAVEncoder.encode(piece),
                        language: WhisperServerProtocol.languageCode(for: options.language),
                        prompt: options.prompt ?? WhisperPrompt.make(glossary: "", language: options.language)
                    ))
                    let took = seconds(ContinuousClock.now - requestStarted)
                    total += took
                    line(String(format: "  %.1f s of audio in %.2f s: %@", Double(piece.count) / 16_000, took, text))
                    texts.append(text)
                } catch {
                    failures.append("a request failed: \(error.localizedDescription)")
                    break
                }
            }
            if !texts.isEmpty { line("text: " + texts.joined(separator: " ")) }
            line("server memory after the requests: \(await residentMegabytes(pid: pid)) MB")
            let openFiles = await temporaryFilesOpen(by: pid)
            line("files the server has open in a temporary folder: \(openFiles.isEmpty ? "none" : openFiles.joined(separator: ", "))")
            if !openFiles.isEmpty { failures.append("the server has files open in a temporary folder") }
            let added = listing(of: watched).subtracting(listingBefore)
            line("files that appeared in temporary folders during the run: \(added.isEmpty ? "none" : added.sorted().joined(separator: ", "))")
            if !added.isEmpty { failures.append("something appeared in a temporary folder") }
        } else {
            line("no --file given: the server was started and stopped without a request")
        }

        let stopStarted = ContinuousClock.now
        await whisper.stop()
        line(String(format: "stopped in %.2f s", seconds(ContinuousClock.now - stopStarted)))
        // The port stops answering and the process is gone a moment after.
        let gone = await waitUntil(timeout: 5) { kill(pid, 0) != 0 && !WhisperServer.isListening(port: port) }
        line("port \(port) closed: \(WhisperServer.isListening(port: port) ? "NO" : "yes"), process \(pid) gone: \(kill(pid, 0) == 0 ? "NO" : "yes")")
        if !gone { failures.append("the server or its port is still there after stop()") }
        let after = await whisperProcesses(matching: modelURL.path)
        line("processes of this model after: \(after.count)")
        if after.count > before.count { failures.append("a process of the server is left") }

        if options.checksRestartRace {
            failures += await restartRace(server: serverURL, model: modelURL)
        }

        if failures.isEmpty {
            line("OK")
        } else {
            for failure in failures { line("FAILED: \(failure)") }
            throw WhisperCommandError("--whisper-check found \(failures.count) problem(s)")
        }
    }

    /// A start that is stopped while the model loads, followed at once by another start: the second
    /// must come up, and only its server may be left. Used to throw a cancellation, because the second
    /// start joined the one that was being stopped.
    private static func restartRace(server: URL, model: URL) async -> [String] {
        var failures: [String] = []
        for round in 1...3 {
            let racing = WhisperServer(server: server, model: model)
            let first = Task { try? await racing.start() }
            // The process is spawned and the model is loading.
            try? await Task.sleep(for: .milliseconds(150))
            let stopping = Task { await racing.stop() }
            let second = Task { () -> String? in
                do {
                    try await racing.start()
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }
            await stopping.value
            let problem = await second.value
            _ = await first.value
            let running = await racing.isRunning
            let servers = await whisperProcesses(matching: model.path).filter { $0.contains("--port") && !$0.contains("/bin/sh") }.count
            line("restart race, round \(round): second start \(problem.map { "FAILED (\($0))" } ?? "succeeded"), "
                + "server \(running ? "running" : "NOT running"), \(servers) server process(es) of this model")
            if let problem { failures.append("round \(round): the start after a stop failed: \(problem)") }
            if !running { failures.append("round \(round): the server is not running after the second start") }
            if servers != 1 { failures.append("round \(round): \(servers) server processes of this model, expected 1") }
            await racing.stop()
        }
        let left = await whisperProcesses(matching: model.path).filter { $0.contains("--port") && !$0.contains("/bin/sh") }.count
        line("server processes of this model left after the rounds: \(left)")
        if left != 0 { failures.append("a server is left after the restart rounds") }
        return failures
    }

    // MARK: Looking at the system

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private static func waitUntil(timeout: TimeInterval, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private static func output(of tool: String, _ arguments: [String]) async -> String {
        guard let result = try? await ProcessRunner.run(
            executable: URL(fileURLWithPath: tool), arguments: arguments, timeout: 10
        ) else { return "" }
        return String(decoding: result.standardOutput, as: UTF8.self)
    }

    /// The processes whose command line mentions the model file: the supervisor and the server.
    static func whisperProcesses(matching modelPath: String) async -> [String] {
        await output(of: "/bin/ps", ["-axo", "pid=,command="])
            .split(separator: "\n")
            .map(String.init)
            .filter { $0.contains(modelPath) && !$0.contains("--whisper-check") }
    }

    static func residentMegabytes(pid: Int32) async -> Int {
        let text = await output(of: "/bin/ps", ["-o", "rss=", "-p", String(pid)]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (Int(text) ?? 0) / 1024
    }

    private static func listeningAddresses(pid: Int32) async -> [String] {
        await output(of: "/usr/sbin/lsof", ["-nP", "-a", "-p", String(pid), "-iTCP", "-sTCP:LISTEN", "-Fn"])
            .split(separator: "\n")
            .filter { $0.hasPrefix("n") }
            .map { String($0.dropFirst()) }
    }

    /// Files the process has open that live in a temporary folder. The folder it runs in is not a
    /// file, and macOS keeps the compiled GPU programs of any app that uses Metal in
    /// `com.apple.metal` under the user's cache folder, which is not something the server writes and
    /// holds no audio, so neither is counted.
    private static func temporaryFilesOpen(by pid: Int32) async -> [String] {
        // `/var` is `/private/var`, and the two spellings turn up in different places.
        func unprivate(_ path: String) -> String { path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path }
        let workingFolder = unprivate(FileManager.default.temporaryDirectory.path)
        return await output(of: "/usr/sbin/lsof", ["-nP", "-p", String(pid), "-Fn"])
            .split(separator: "\n")
            .filter { $0.hasPrefix("n/") }
            .map { String($0.dropFirst()) }
            .filter { $0.hasPrefix("/tmp/") || $0.hasPrefix("/private/tmp/") || $0.hasPrefix("/private/var/folders/") || $0.hasPrefix("/var/folders/") }
            .filter { !$0.contains("/com.apple.metal/") && unprivate($0) != workingFolder }
            // The scratch folder of a run holds the model and the build, which are not temporary files.
            .filter { !$0.hasSuffix(".bin") && !$0.hasSuffix(".dylib") && !$0.contains("/whisper-server") }
    }

    private static func temporaryFolders() -> [URL] {
        [FileManager.default.temporaryDirectory, URL(fileURLWithPath: "/tmp"), URL(fileURLWithPath: NSHomeDirectory())]
    }

    /// The names directly inside each folder, so that a file that appears can be seen.
    private static func listing(of folders: [URL]) -> Set<String> {
        var names = Set<String>()
        for folder in folders {
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for entry in entries { names.insert(folder.appendingPathComponent(entry).path) }
        }
        return names
    }
}
