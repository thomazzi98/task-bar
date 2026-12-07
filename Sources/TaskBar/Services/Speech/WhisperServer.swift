import Darwin
import Foundation
import TaskBarCore

enum WhisperServerError: LocalizedError, Equatable {
    case notRunning
    case startFailed(String)
    case timedOut
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: "whisper-server is not running."
        case .startFailed(let reason): "whisper-server did not start: \(reason)"
        case .timedOut: "whisper-server did not answer in time."
        case .requestFailed(let reason): "whisper-server could not transcribe: \(reason)"
        }
    }
}

/// One `whisper-server` process, run under the supervisor script, and the HTTP calls to it.
///
/// Everything goes over loopback: the server is bound to 127.0.0.1 on a port picked when it starts,
/// the audio travels in the request and the text comes back in the answer, and the server is given
/// no way to write either to disk (`WhisperServerProtocol.arguments`). It starts on `start()` and
/// ends on `stop()`, on the supervisor's pipe closing, or when the app quits.
actor WhisperServer {
    /// How long a cold start may take before it is given up: the model is 574 MB and is read from
    /// disk, which on a busy Mac can take several seconds.
    static let startTimeout: TimeInterval = 30
    static let requestTimeout: TimeInterval = 25

    let serverURL: URL
    let modelURL: URL

    private let handle = ProcessHandle()
    private var port: Int?
    /// The server answered its health check, so a request can be sent. The port is known from the
    /// moment the process starts, which is earlier.
    private var isReady = false
    private var starting: Task<Void, any Error>?
    private var watchers: [Task<Void, Never>] = []
    private let session: URLSession

    init(server: URL, model: URL) {
        serverURL = server
        modelURL = model
        let configuration = URLSessionConfiguration.ephemeral
        // Loopback only, whatever the system's proxy settings say.
        configuration.connectionProxyDictionary = [:]
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = Self.requestTimeout
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        session = URLSession(configuration: configuration)
    }

    /// The server's own process id, once it has started.
    nonisolated var processIdentifier: Int32? { handle.serverPID }

    var isRunning: Bool { isReady && port != nil && handle.isAlive }

    /// Starts the server if it is not running, and returns once it answers its health check.
    /// Calls that arrive while it starts wait for the same start.
    func start() async throws {
        if isRunning { return }
        // A start that a stop has cancelled is on its way out, and joining it would end this call in
        // a cancellation nobody asked for: a start right after a stop is a new start.
        if let starting, !starting.isCancelled {
            try await starting.value
            return
        }
        let task = Task { try await self.launch() }
        starting = task
        // Not `nil` outright: by the time a cancelled start unwinds, a newer one may have replaced it.
        defer { if starting == task { starting = nil } }
        try await task.value
    }

    /// Stops the server and waits for it to be gone.
    func stop() async {
        starting?.cancel()
        await terminateCurrent()
    }

    /// Ends the process there is, if any, without touching a start in progress: a start that
    /// replaces a server uses it too.
    private func terminateCurrent() async {
        let taken = handle.take()
        port = nil
        isReady = false
        for watcher in watchers { watcher.cancel() }
        watchers = []
        guard let taken else { return }
        // Returns once the server itself is gone, killing it if it ignores the request to stop.
        let outcome = await WhisperServerProtocol.stop(supervisor: taken.process, command: taken.server)
        if outcome != .exited { Log.voice.error("whisper-server did not stop when asked: \(String(describing: outcome), privacy: .public)") }
    }

    /// For the app quitting: no actor hop, and only as much waiting as the server needs to be gone.
    nonisolated func terminateNow() {
        guard let taken = handle.take() else { return }
        WhisperServerProtocol.stopBlocking(supervisor: taken.process, command: taken.server)
    }

    /// Sends one request and returns the text that came back, trimmed.
    func transcribe(_ request: WhisperServerProtocol.Request) async throws -> String {
        guard isReady, let port, handle.isAlive,
              let url = WhisperServerProtocol.url(port: port, path: WhisperServerProtocol.inferencePath)
        else { throw WhisperServerError.notRunning }

        let encoded = WhisperServerProtocol.encode(request)
        var urlRequest = URLRequest(url: url, timeoutInterval: Self.requestTimeout)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue(encoded.contentType, forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = encoded.body

        do {
            let (data, response) = try await session.data(for: urlRequest)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // An error is sometimes sent as JSON with a success status, and parsing says so.
            let text = try WhisperServerProtocol.parse(data)
            guard status == 200 else { throw WhisperServerError.requestFailed("HTTP \(status)") }
            return text
        } catch let error as WhisperServerError {
            throw error
        } catch let error as WhisperServerProtocol.ResponseError {
            throw WhisperServerError.requestFailed(error.localizedDescription)
        } catch let error as URLError where error.code == .timedOut {
            throw WhisperServerError.timedOut
        } catch {
            throw WhisperServerError.requestFailed(Log.describe(error))
        }
    }

    // MARK: Starting

    private func launch() async throws {
        await terminateCurrent()
        // Stopped while the old server was being ended: nothing is started, so that it cannot take
        // the place of the start that came after the stop.
        try Task.checkCancellation()
        let chosen = try Self.freePort()
        let launch = WhisperServerProtocol.supervised(
            serverURL, arguments: WhisperServerProtocol.arguments(model: modelURL, port: chosen)
        )
        let process = StreamingProcess(
            executable: launch.executable,
            arguments: launch.arguments,
            // Nowhere the person's files are. The server writes nothing, and if a build of it ever
            // does, it is not in the way.
            workingDirectory: FileManager.default.temporaryDirectory
        )
        do {
            try process.start()
        } catch {
            throw WhisperServerError.startFailed(error.localizedDescription)
        }
        handle.set(process)
        port = chosen
        Log.voice.info("whisper-server starting on a local port")

        // Its output is read so that its pipe never fills; the first line is its process id.
        let reader = Task { [handle] in
            for await line in process.lines {
                if handle.serverPID == nil,
                   let pid = WhisperServerProtocol.processIdentifier(fromSupervisorLine: String(decoding: line, as: UTF8.self)),
                   let identity = ProcessIdentity(processIdentifier: pid) {
                    handle.setServer(identity, of: process)
                }
            }
        }
        let exit = Task { [weak self] in
            let ended = await process.waitForExit()
            await self?.serverEnded(process, exit: ended)
        }
        watchers = [reader, exit]

        do {
            try await waitUntilHealthy(process: process, port: chosen)
        } catch {
            // Cancelled, timed out or ended: nothing is left running that nobody is waiting for. Only
            // this start's own process: a stop has already taken it, and a newer start may be running.
            if handle.isCurrent(process) { await terminateCurrent() }
            throw error
        }
        guard handle.isCurrent(process) else { throw CancellationError() }
        isReady = true
        Log.voice.info("whisper-server is ready")
    }

    private func serverEnded(_ process: StreamingProcess, exit: StreamingProcess.Exit) {
        // Only the one that is current: a stop or a restart has already moved on.
        guard handle.isCurrent(process) else { return }
        _ = handle.take()
        port = nil
        isReady = false
        Log.voice.error("whisper-server ended by itself with status \(exit.status, privacy: .public)")
    }

    private func waitUntilHealthy(process: StreamingProcess, port: Int) async throws {
        guard let url = WhisperServerProtocol.url(port: port, path: WhisperServerProtocol.healthPath) else {
            throw WhisperServerError.startFailed("no address")
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(Self.startTimeout))
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            guard handle.isCurrent(process), handle.isAlive else {
                throw WhisperServerError.startFailed(await Self.failureReason(of: process))
            }
            var request = URLRequest(url: url, timeoutInterval: 2)
            request.httpMethod = "GET"
            if let (_, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 {
                return
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw WhisperServerError.timedOut
    }

    /// Why the server went away before it was ready, from the end of what it wrote.
    private static func failureReason(of process: StreamingProcess) async -> String {
        guard let exit = await process.waitForExit(timeout: 1) else { return "it ended" }
        let tail = exit.standardErrorTail.split(separator: "\n").last.map(String.init) ?? ""
        return tail.isEmpty ? "it exited with status \(exit.status)" : String(tail.prefix(200))
    }

    // MARK: Port

    /// A port nobody is listening on, asked of the system by binding port 0 on loopback.
    static func freePort() throws -> Int {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw WhisperServerError.startFailed("no socket") }
        defer { close(descriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr(WhisperServerProtocol.host)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { throw WhisperServerError.startFailed("no free port") }

        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(descriptor, $0, &length) }
        }
        guard named == 0 else { throw WhisperServerError.startFailed("no free port") }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    /// Whether something accepts connections on this port of loopback, for the doctor command.
    static func isListening(port: Int) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr(WhisperServerProtocol.host)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return connected == 0
    }

    /// The port the server was started on, for the doctor command.
    var currentPort: Int? { port }
}

/// The process and its id, behind a lock, so that the app can end it from any thread while it quits.
final class ProcessHandle: @unchecked Sendable {
    /// What `take()` hands over: the supervisor, and the server it runs once its first line was read.
    struct Taken {
        let process: StreamingProcess
        let server: ProcessIdentity?
    }

    private let lock = NSLock()
    private var process: StreamingProcess?
    private var server: ProcessIdentity?

    func set(_ process: StreamingProcess) {
        lock.withLock {
            self.process = process
            server = nil
        }
    }

    /// Records the server `process` started. Ignored when that process is no longer the current one:
    /// a line that was read after a stop describes a server that is already being ended.
    func setServer(_ identity: ProcessIdentity, of process: StreamingProcess) {
        lock.withLock {
            guard self.process === process else { return }
            server = identity
        }
    }

    /// The server's own id (not the supervisor's), from the line the supervisor printed.
    var serverPID: Int32? { lock.withLock { server?.processIdentifier } }

    var isAlive: Bool { lock.withLock { process != nil } }

    func isCurrent(_ candidate: StreamingProcess) -> Bool {
        lock.withLock { process === candidate }
    }

    /// Hands over the process and forgets it, so only one caller ever ends it.
    func take() -> Taken? {
        lock.withLock {
            defer {
                process = nil
                server = nil
            }
            return process.map { Taken(process: $0, server: server) }
        }
    }
}
