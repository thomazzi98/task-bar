import Foundation

public enum StreamingProcessError: Error, Equatable, LocalizedError {
    /// The input was closed, or the child has exited or is being stopped.
    case notRunning
    /// The child stopped reading its input for too long.
    case writeStalled
    /// The write failed with this `errno`; `EPIPE` means the child closed its input.
    case writeFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case .notRunning: "The process is not running."
        case .writeStalled: "The process stopped reading its input."
        case .writeFailed(let code): "Writing to the process failed: \(String(cString: strerror(code)))."
        }
    }
}

/// A child process that stays alive: its input pipe stays open and its output arrives line by line.
///
/// `ProcessRunner` deliberately avoids pipes, because a command that runs to completion never needs
/// them. A conversation with a long-lived child does, and pipes bring three hazards that this type
/// exists to contain:
///
/// - Writing to a child that has died raises SIGPIPE, which would kill the whole app. The write
///   descriptor opts out of the signal, so the failure is a thrown error instead.
/// - A child that stops reading can block a writer forever. The write descriptor is non-blocking,
///   and a write that makes no progress for too long fails.
/// - A grandchild that inherited the output pipe can keep it open after the child is gone. Once the
///   child has exited, the output gets a short grace period to drain and is then closed.
///
/// All callbacks from the operating system (pipe readers, the termination handler) are plain
/// dispatch closures that only touch state behind `lock`, so nothing here is actor-isolated.
public final class StreamingProcess: @unchecked Sendable {
    /// How the child ended.
    public struct Exit: Sendable, Equatable {
        /// The exit status, or the signal number when `wasSignalled`.
        public let status: Int32
        public let wasSignalled: Bool
        /// The end of what the child wrote to standard error, trimmed.
        public let standardErrorTail: String

        public init(status: Int32, wasSignalled: Bool, standardErrorTail: String) {
            self.status = status
            self.wasSignalled = wasSignalled
            self.standardErrorTail = standardErrorTail
        }
    }

    public static let standardErrorTailLimit = 4 * 1024

    /// One element per line of standard output, without the line terminator. An unterminated last
    /// line is delivered at end of file. The stream finishes when the output closes.
    public let lines: AsyncStream<Data>

    private let linesContinuation: AsyncStream<Data>.Continuation
    private let executable: URL
    private let arguments: [String]
    private let workingDirectory: URL?
    private let environment: [String: String]
    private let writeStallTimeout: TimeInterval
    private let drainGracePeriod: TimeInterval

    private let process = Process()
    /// Serialises writes, so two lines never interleave on the pipe.
    private let writeQueue = DispatchQueue(label: "taskbar.streaming-process.write")
    /// Runs both pipe readers, so output is delivered in order.
    private let readQueue = DispatchQueue(label: "taskbar.streaming-process.read")

    private let lock = NSLock()
    // Everything below is guarded by `lock`.
    private var hasStarted = false
    private var pid: Int32?
    private var inputDescriptor: Int32 = -1
    private var isInputClosed = false
    private var terminationRequested = false
    private var termination: (status: Int32, signalled: Bool)?
    private var outputFinished = false
    private var errorFinished = false
    private var readers: [DispatchSourceRead] = []
    private var lineBuffer = LineBuffer()
    private var errorTail = Data()
    private var exit: Exit?
    private var waiters: [UInt64: CheckedContinuation<Exit?, Never>] = [:]
    private var nextWaiterID: UInt64 = 0

    /// - Parameters:
    ///   - environment: Merged over the environment this process inherited.
    ///   - writeStallTimeout: How long a write may make no progress before it fails.
    ///   - drainGracePeriod: How long the output may stay open after the child has exited.
    public init(
        executable: URL,
        arguments: [String],
        workingDirectory: URL?,
        environment: [String: String] = [:],
        writeStallTimeout: TimeInterval = 15,
        drainGracePeriod: TimeInterval = 1
    ) {
        self.executable = executable
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.writeStallTimeout = writeStallTimeout
        self.drainGracePeriod = drainGracePeriod
        (lines, linesContinuation) = AsyncStream<Data>.makeStream()
    }

    deinit {
        let (running, childPID, descriptor) = lock.withLock { () -> (Bool, Int32?, Int32) in
            let descriptor = inputDescriptor
            inputDescriptor = -1
            return (hasStarted && termination == nil, self.pid, descriptor)
        }
        if descriptor >= 0 { close(descriptor) }
        for reader in readers { reader.cancel() }
        linesContinuation.finish()
        if running, let childPID {
            kill(childPID, SIGTERM)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
                // Nothing can observe the exit any more, so this is the only backstop.
                if kill(childPID, 0) == 0 { kill(childPID, SIGKILL) }
            }
        }
    }

    /// The child's process identifier, once it has started.
    public var processIdentifier: Int32? {
        lock.withLock { pid }
    }

    public func start() throws {
        let alreadyStarted = lock.withLock { () -> Bool in
            defer { hasStarted = true }
            return hasStarted
        }
        guard !alreadyStarted else { throw ProcessRunnerError.launchFailed("The process was already started.") }

        guard let pipes = Self.makePipes(count: 3) else {
            resolve(Exit(status: -1, wasSignalled: false, standardErrorTail: ""))
            throw ProcessRunnerError.launchFailed("Could not create pipes.")
        }
        let (inputPipe, outputPipe, errorPipe) = (pipes[0], pipes[1], pipes[2])

        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process.standardInput = FileHandle(fileDescriptor: inputPipe.read, closeOnDealloc: false)
        process.standardOutput = FileHandle(fileDescriptor: outputPipe.write, closeOnDealloc: false)
        process.standardError = FileHandle(fileDescriptor: errorPipe.write, closeOnDealloc: false)
        process.terminationHandler = { [weak self] process in
            self?.childDidTerminate(
                status: process.terminationStatus,
                signalled: process.terminationReason == .uncaughtSignal
            )
        }

        do {
            try process.run()
        } catch {
            for descriptor in [inputPipe.read, inputPipe.write, outputPipe.read, outputPipe.write, errorPipe.read, errorPipe.write] {
                close(descriptor)
            }
            resolve(Exit(status: -1, wasSignalled: false, standardErrorTail: ""))
            throw ProcessRunnerError.launchFailed(error.localizedDescription)
        }

        // The child owns these ends now. Keeping ours open would stop end of file from ever arriving.
        close(inputPipe.read)
        close(outputPipe.write)
        close(errorPipe.write)

        // The child never sees this descriptor (close-on-exec), so only this process can hold the
        // pipe open, and a dead child turns the next write into EPIPE instead of a signal.
        _ = fcntl(inputPipe.write, F_SETNOSIGPIPE, 1)
        Self.makeNonBlocking(inputPipe.write)

        let closeInputAtOnce = lock.withLock { () -> Bool in
            pid = process.processIdentifier
            inputDescriptor = inputPipe.write
            return isInputClosed
        }
        if closeInputAtOnce { releaseInputDescriptor() }

        startReading(descriptor: outputPipe.read, isOutput: true)
        startReading(descriptor: errorPipe.read, isOutput: false)
    }

    /// Writes one line, appending the newline. Blocks until the child has taken all of it.
    ///
    /// Throws when the input is closed, the child is gone or the child stops reading.
    public func write(line: Data) throws {
        var payload = line
        payload.append(UInt8(ascii: "\n"))
        try writeQueue.sync { try writeAll(payload) }
    }

    /// Closes the child's standard input, which is how a well-behaved child is told to finish.
    public func closeInput() {
        let shouldClose = lock.withLock { () -> Bool in
            defer { isInputClosed = true }
            return !isInputClosed
        }
        guard shouldClose else { return }
        // Queued behind any write in progress, so the descriptor is never closed under a write.
        writeQueue.async { [weak self] in self?.releaseInputDescriptor() }
    }

    /// Sends SIGTERM and, if the child is still there after `gracePeriod`, SIGKILL. Safe to repeat.
    public func terminate(gracePeriod: TimeInterval = 2) {
        let target = lock.withLock { () -> Int32? in
            guard let pid = self.pid, termination == nil, !terminationRequested else { return nil }
            terminationRequested = true
            return pid
        }
        guard let target else { return }

        closeInput()
        kill(target, SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + max(gracePeriod, 0)) { [weak self] in
            guard let self, self.lock.withLock({ self.termination == nil }) else { return }
            kill(target, SIGKILL)
        }
    }

    /// Waits until the child has exited and its output and error streams have drained.
    public func waitForExit() async -> Exit {
        await wait(timeout: nil) ?? Exit(status: -1, wasSignalled: false, standardErrorTail: "")
    }

    /// Like `waitForExit()`, but gives up with `nil` after `timeout` seconds.
    public func waitForExit(timeout: TimeInterval) async -> Exit? {
        await wait(timeout: timeout)
    }

    // MARK: Writing

    private func writeAll(_ data: Data) throws {
        let descriptor = try lock.withLock { () -> Int32 in
            guard inputDescriptor >= 0, !isInputClosed, termination == nil else {
                throw StreamingProcessError.notRunning
            }
            return inputDescriptor
        }

        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            var lastProgress = DispatchTime.now()
            while offset < bytes.count {
                let written = Darwin.write(descriptor, base + offset, bytes.count - offset)
                if written > 0 {
                    offset += written
                    lastProgress = .now()
                    continue
                }
                switch written < 0 ? errno : EAGAIN {
                case EINTR:
                    continue
                case EAGAIN:
                    // The pipe is full. Wait for room in short slices, so a close or an exit that
                    // happens meanwhile is noticed.
                    let stalled = Double(DispatchTime.now().uptimeNanoseconds - lastProgress.uptimeNanoseconds) / 1e9
                    guard stalled < writeStallTimeout else { throw StreamingProcessError.writeStalled }
                    let isStillOpen = lock.withLock { !isInputClosed && termination == nil }
                    guard isStillOpen else { throw StreamingProcessError.notRunning }
                    var wait = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                    _ = poll(&wait, 1, 200)
                case let code:
                    throw StreamingProcessError.writeFailed(code)
                }
            }
        }
    }

    private func releaseInputDescriptor() {
        let descriptor = lock.withLock { () -> Int32 in
            defer { inputDescriptor = -1 }
            return inputDescriptor
        }
        if descriptor >= 0 { close(descriptor) }
    }

    // MARK: Reading

    private func startReading(descriptor: Int32, isOutput: Bool) {
        Self.makeNonBlocking(descriptor)
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: readQueue)
        source.setEventHandler { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            let count = read(descriptor, &buffer, buffer.count)
            if count > 0, let self {
                self.receive(Data(buffer[..<count]), isOutput: isOutput)
            } else if count < 0, errno == EINTR || errno == EAGAIN {
                return
            } else {
                // End of file, a read error, or nobody left to deliver to.
                source.cancel()
            }
        }
        // The descriptor is closed here and nowhere else, after the last event handler has run.
        source.setCancelHandler { [weak self] in
            close(descriptor)
            self?.readerFinished(isOutput: isOutput)
        }
        lock.withLock { readers.append(source) }
        source.resume()
    }

    private func receive(_ chunk: Data, isOutput: Bool) {
        if isOutput {
            let complete = lock.withLock { lineBuffer.append(chunk) }
            for line in complete { linesContinuation.yield(line) }
        } else {
            lock.withLock {
                errorTail.append(chunk)
                if errorTail.count > Self.standardErrorTailLimit {
                    errorTail = Data(errorTail.suffix(Self.standardErrorTailLimit))
                }
            }
        }
    }

    private func readerFinished(isOutput: Bool) {
        if isOutput {
            if let tail = lock.withLock({ lineBuffer.flush() }) { linesContinuation.yield(tail) }
            linesContinuation.finish()
        }
        lock.withLock {
            if isOutput { outputFinished = true } else { errorFinished = true }
        }
        resolveIfDrained()
    }

    private func childDidTerminate(status: Int32, signalled: Bool) {
        lock.withLock { termination = (status, signalled) }
        resolveIfDrained()
        // A grandchild can hold the pipes open long after the child is gone. Stop waiting for it.
        readQueue.asyncAfter(deadline: .now() + drainGracePeriod) { [weak self] in
            guard let self else { return }
            let sources = self.lock.withLock { self.readers }
            for source in sources { source.cancel() }
        }
    }

    // MARK: Exit

    private func resolveIfDrained() {
        let result: Exit? = lock.withLock {
            guard exit == nil, let termination, outputFinished, errorFinished else { return nil }
            let tail = String(decoding: errorTail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return Exit(status: termination.status, wasSignalled: termination.signalled, standardErrorTail: tail)
        }
        if let result { resolve(result) }
    }

    private func resolve(_ result: Exit) {
        let pending = lock.withLock { () -> [CheckedContinuation<Exit?, Never>] in
            guard exit == nil else { return [] }
            exit = result
            readers.removeAll()
            defer { waiters.removeAll() }
            return Array(waiters.values)
        }
        linesContinuation.finish()
        for waiter in pending { waiter.resume(returning: result) }
        closeInput()
    }

    private func wait(timeout: TimeInterval?) async -> Exit? {
        let id = lock.withLock { () -> UInt64 in
            defer { nextWaiterID += 1 }
            return nextWaiterID
        }
        return await withCheckedContinuation { continuation in
            let known = lock.withLock { () -> Exit? in
                if let exit { return exit }
                waiters[id] = continuation
                return nil
            }
            if let known {
                continuation.resume(returning: known)
                return
            }
            guard let timeout else { return }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                // Whoever removes the waiter from the table is the one that resumes it.
                let expired = self.lock.withLock { self.waiters.removeValue(forKey: id) }
                expired?.resume(returning: nil)
            }
        }
    }

    // MARK: Descriptors

    /// Pipes whose ends do not leak into other children: the descriptors the child needs are
    /// handed over explicitly and everything else closes on exec. All or nothing.
    private static func makePipes(count: Int) -> [(read: Int32, write: Int32)]? {
        var pipes: [(read: Int32, write: Int32)] = []
        for _ in 0..<count {
            var descriptors: [Int32] = [-1, -1]
            guard pipe(&descriptors) == 0 else {
                for opened in pipes {
                    close(opened.read)
                    close(opened.write)
                }
                return nil
            }
            for descriptor in descriptors { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }
            pipes.append((descriptors[0], descriptors[1]))
        }
        return pipes
    }

    private static func makeNonBlocking(_ descriptor: Int32) {
        let flags = fcntl(descriptor, F_GETFL)
        if flags >= 0 { _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) }
    }
}
