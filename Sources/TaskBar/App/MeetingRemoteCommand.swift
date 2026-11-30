import AppKit
import Darwin
import Foundation
import TaskBarCore

/// `--meeting-remote-serve`: the remote view, for real, serving a scripted meeting. It builds the app's
/// own view models, starts a real meeting session with no audio and a stand-in for Claude Code (a
/// small shell script that streams fixed answers, one that fails, and words that look like markup),
/// turns "Show answers on another device" on as the card's button does, and asks for answers at
/// intervals, so the page and the event stream can be fetched from this Mac (or a phone) while it
/// runs. Nothing is recorded and nothing is sent to Claude.
///
/// It prints the link on a line of its own, `URL: http://…`, and then what happens. When it ends it
/// turns the view off and checks that the port is closed.
enum MeetingRemoteCommand: Sendable {
    case serve(MeetingRemoteOptions)
    /// A flag that is ours but was given wrong. Reported instead of falling through to the GUI.
    case usageError(String)

    static let flag = "--meeting-remote-serve"

    /// Only the browser check puts a window on screen, which a process that is not allowed windows
    /// cannot do.
    var needsWindowServer: Bool {
        if case .serve(let options) = self { return options.browserCheck != nil }
        return false
    }

    static func parse(options: [String]) -> MeetingRemoteCommand {
        func value(_ flag: String) -> String? {
            guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1),
                  !options[index + 1].hasPrefix("--")
            else { return nil }
            return options[index + 1]
        }
        func seconds(_ flag: String) throws -> TimeInterval? {
            guard options.contains(flag) else { return nil }
            guard let text = value(flag), let number = Double(text), number >= 0, number <= 600 else {
                throw MeetingRemoteError("\(flag) takes a number of seconds, such as \(flag) 5.")
            }
            return number
        }
        func count(_ flag: String, upTo limit: Int) throws -> Int? {
            guard options.contains(flag) else { return nil }
            guard let text = value(flag), let number = Int(text), (0...limit).contains(number) else {
                throw MeetingRemoteError("\(flag) takes a number from 0 to \(limit), such as \(flag) 2.")
            }
            return number
        }
        do {
            var parsed = MeetingRemoteOptions()
            parsed.seconds = try seconds("--seconds") ?? parsed.seconds
            parsed.interval = try seconds("--interval") ?? parsed.interval
            if parsed.interval < 0.1 { throw MeetingRemoteError("--interval takes at least 0.1 seconds.") }
            parsed.newLinkAt = try seconds("--new-link-at")
            parsed.turnOffAt = try seconds("--turn-off-at")
            parsed.endMeetingAt = try seconds("--end-meeting-at")
            parsed.sleepAt = try seconds("--sleep-at")
            parsed.stalledReaders = try count("--stalled-readers", upTo: 4) ?? 0
            parsed.flood = try count("--flood", upTo: 60) ?? 0
            if options.contains("--browser-check") {
                guard let path = value("--browser-check") else {
                    throw MeetingRemoteError("--browser-check takes the folder to write the page's pictures into.")
                }
                parsed.browserCheck = URL(fileURLWithPath: path, isDirectory: true)
            }
            return .serve(parsed)
        } catch let problem as MeetingRemoteError {
            return .usageError(problem.message)
        } catch {
            return .usageError("\(error)")
        }
    }
}

struct MeetingRemoteOptions: Sendable {
    /// How long the view stays on, counted from the moment it is.
    var seconds: TimeInterval = 30
    /// Between one step of an answer and the next.
    var interval: TimeInterval = 1.2
    /// Each of these acts once, that many seconds after the link was printed.
    var newLinkAt: TimeInterval?
    var turnOffAt: TimeInterval?
    var endMeetingAt: TimeInterval?
    /// Posts the notification the Mac sends before it sleeps, which the view turns itself off at.
    var sleepAt: TimeInterval?
    /// Loads the page in a web view of this process, checks what it shows and writes pictures of it here.
    var browserCheck: URL?
    /// Readers that ask for the stream and never read it (see `MeetingRemoteStalledReader`).
    var stalledReaders = 0
    /// Instead of the usual script, that many questions of the longest length, one after another: enough
    /// to fill what a stalled reader's connection can hold.
    var flood = 0
}

struct MeetingRemoteError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum MeetingRemoteReports {
    @MainActor
    static func run(_ command: MeetingRemoteCommand) async throws {
        switch command {
        case .serve(let options):
            let run = MeetingRemoteRun(options: options)
            try await run.run()
            withExtendedLifetime(run) {}
        case .usageError(let message): throw DeveloperUsageError(message: message)
        }
    }
}

/// One `--meeting-remote-serve` run.
@MainActor
final class MeetingRemoteRun {
    private let options: MeetingRemoteOptions
    private let started = ContinuousClock.now
    private var problems: [String] = []
    private var meetings: MeetingsViewModel!
    private var remote: MeetingRemoteViewModel!
    private var lastReaders = 0

    init(options: MeetingRemoteOptions) {
        self.options = options
    }

    func run() async throws {
        try ScreenRecordingReports.requireBundle("--meeting-remote-serve")
        guard #available(macOS 26.0, *) else { throw MeetingRemoteError("Meetings need macOS 26 or later.") }
        // Lines reach a file that is being read while this runs.
        setvbuf(stdout, nil, _IOLBF, 0)

        let interfaces = NetworkInterfaces.current()
        print("interfaces:        " + interfaces.map { "\($0.name) \($0.address)\($0.isUp ? "" : " (down)")" }.joined(separator: ", "))
        guard let chosen = RemoteAddress.best(from: interfaces) else {
            throw MeetingRemoteError("this Mac has no local network address to share")
        }
        print("chosen:            \(chosen.name) \(chosen.address)")

        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("taskbar-remote-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: scratch) }
        let suite = "taskbar.remote.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let paths = AppPaths(
            supportDirectory: scratch.appendingPathComponent("support", isDirectory: true),
            claudeDirectory: scratch.appendingPathComponent("claude", isDirectory: true),
            meetingsDirectory: scratch.appendingPathComponent("meetings", isDirectory: true),
            recordingsDirectory: scratch.appendingPathComponent("recordings", isDirectory: true)
        )
        let settings = SettingsStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        settings.summarizesOnStop = false
        meetings = MeetingsViewModel(settings: settings, paths: paths, appState: AppState())
        remote = MeetingRemoteViewModel(meetings: meetings)

        // The assistant is a stand-in that streams fixed answers: nothing is sent to Claude and no tokens are spent.
        let standIn = scratch.appendingPathComponent("claude")
        try MeetingRemoteStandIn.script(step: options.interval).write(to: standIn, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: standIn.path)
        setenv(ClaudeCLILocator.overrideVariable, standIn.path, 1)
        // A meeting with no audio at all: the session, its assistant and its answer cards are the real ones.
        meetings.capture = MeetingCapture(requestMicrophone: { true }, makeSources: { (nil, nil) })

        check("it cannot be turned on while no meeting records", !remote.isAvailable)
        meetings.draft.title = "Scripted meeting"
        meetings.startRecording()
        try await wait("the meeting to start", timeout: .seconds(90)) { meetings.phase == .recording || meetings.phase == .idle }
        guard meetings.phase == .recording else {
            throw MeetingRemoteError("the meeting did not start: \(meetings.startProblem?.message ?? "no reason given")")
        }
        note("meeting is recording")
        check("it can be turned on while one does", remote.isAvailable)

        note("turning the view on")
        remote.turnOn()
        try await wait("the listener to start", timeout: .seconds(15)) { remote.phase == .on || remote.phase == .off }
        guard remote.phase == .on, let url = remote.url else {
            print("problem:           \(remote.problem?.message ?? "no reason given")")
            throw MeetingRemoteError("the view did not start")
        }
        print("URL: \(url)")
        let port = UInt16(URL(string: url)?.port ?? 0)
        print("PORT: \(port)")
        check("the link is the chosen address, a port and a 26 character token", url.hasPrefix("http://\(chosen.address):\(port)/k/") && url.split(separator: "/").last?.count == RemoteToken.length)
        if let image = QRCode.image(for: url, side: 132) {
            check("the QR code decodes to the link", QRCode.decode(image) == url)
        } else {
            check("the QR code could be drawn", false)
        }
        check("127.0.0.1 does not answer (it listens on the chosen address only)", !Self.canConnect(host: "127.0.0.1", port: port))
        check("the chosen address answers", Self.canConnect(host: chosen.address, port: port))

        var stalled: [MeetingRemoteStalledReader] = []
        defer { for reader in stalled { reader.close() } }
        if options.stalledReaders > 0 {
            let path = (URL(string: url)?.path ?? "") + "/events"
            for _ in 0..<options.stalledReaders {
                if let reader = MeetingRemoteStalledReader.open(host: chosen.address, port: port, path: path) { stalled.append(reader) }
            }
            check("\(options.stalledReaders) reader(s) that never read connected", stalled.count == options.stalledReaders)
            try await wait("the readers to be counted", timeout: .seconds(5)) { remote.readers == stalled.count }
            check("they are counted as readers", remote.readers == stalled.count)
        }

        let script = Task { await self.playScript() }
        let actions = Task { await self.runTimedActions() }
        if let browser = options.browserCheck {
            do {
                try await MeetingRemoteBrowserCheck(
                    url: url, output: browser, expectedEnd: expectedEnd, note: { self.note($0) }, check: { self.check($0, $1) }
                ).run()
            } catch {
                check("the browser check ran: \(error)", false)
            }
        }

        // Watch the readers until the time is up.
        let deadline = ContinuousClock.now.advanced(by: .seconds(options.seconds))
        while ContinuousClock.now < deadline {
            if remote.readers != lastReaders {
                lastReaders = remote.readers
                note("readers: \(lastReaders)")
            }
            if remote.phase == .off { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        script.cancel()
        actions.cancel()

        if remote.phase == .on {
            note("turning the view off")
            remote.turnOff()
        }
        try await Task.sleep(for: .milliseconds(800))
        if !stalled.isEmpty {
            // Their connections are this process's own: they only close for the server, or when it ends.
            note("staying up three more seconds, for the readers that never read to be let go")
            try await Task.sleep(for: .seconds(3))
        }
        check("the view is off", remote.phase == .off && remote.url == nil)
        check("the port is closed (nothing accepts a connection on it)", !Self.canConnect(host: chosen.address, port: port))
        if let reason = remote.problem { print("problem:           \(reason.message)") }

        if meetings.phase.isLive {
            meetings.stopRecording()
            try await wait("the meeting to be saved", timeout: .seconds(60)) { meetings.phase == .done && !meetings.isFinalizing }
        }
        note("the meeting ended with \(meetings.cards.count) answer card(s): " + meetings.cards.map { "\($0.action.title) \($0.state)" }.joined(separator: ", "))

        print(problems.isEmpty ? "result:            ok" : "result:            \(problems.count) problem(s)")
        if !problems.isEmpty { throw MeetingRemoteError("\(problems.count) check(s) failed") }
    }

    /// What the first of the timed options does to the page's stream, if one was given.
    private var expectedEnd: RemoteEndReason? {
        let candidates: [(at: TimeInterval, reason: RemoteEndReason)] = [
            options.newLinkAt.map { ($0, .newLink) },
            options.sleepAt.map { ($0, .sleep) },
            options.endMeetingAt.map { ($0, .meetingEnded) },
            options.turnOffAt.map { ($0, .turnedOff) }
        ].compactMap { $0 }
        return candidates.min { $0.at < $1.at }?.reason
    }

    // MARK: The scripted meeting

    /// Asks for one answer after another, as the person would press the keys, and waits for each to end.
    private func playScript() async {
        func ask(_ action: MeetingAction, then: (() async -> Void)? = nil) async {
            guard !Task.isCancelled, meetings.phase.isLive else { return }
            let before = meetings.cards.count
            note("asking: \(action.title)")
            meetings.run(action)
            if let then { await then(); return }
            for _ in 0..<600 {
                if meetings.cards.count > before, meetings.cards.last?.isFinished == true { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            note("answer: \(action.title) \(meetings.cards.last.map { "\($0.state)" } ?? "none")")
            try? await Task.sleep(for: .seconds(options.interval))
        }
        try? await Task.sleep(for: .seconds(options.interval))
        if options.flood > 0 {
            await playFlood()
            return
        }
        await ask(.answerLastQuestion)
        await ask(.whatToSayNow)
        await ask(.catchUp)
        await ask(.explain)
        // An answer the person stops while it is being written.
        await ask(.question("What is the budget?")) { [self] in
            try? await Task.sleep(for: .seconds(options.interval * 1.7))
            meetings.stopCurrentAnswer()
            note("answer stopped by the person")
            try? await Task.sleep(for: .seconds(options.interval))
        }
        note("the script is over")
    }

    /// Questions as long as one may be, so that each answer card is as heavy as it can be on the wire.
    private func playFlood() async {
        for index in 0..<options.flood {
            guard !Task.isCancelled, meetings.phase.isLive else { return }
            let before = meetings.cards.count
            meetings.run(.question("Flood \(index): " + String(repeating: "lorem ipsum ", count: 1_800)))
            for _ in 0..<300 {
                if meetings.cards.count > before, meetings.cards.last?.isFinished == true { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            note("flood: question \(index + 1) of \(options.flood) answered")
        }
        note("the flood is over")
    }

    private struct TimedAction {
        var at: TimeInterval
        var what: String
        var act: @MainActor () -> Void
    }

    private func runTimedActions() async {
        var due: [TimedAction] = []
        if let time = options.newLinkAt {
            due.append(TimedAction(at: time, what: "a new link") { [self] in
                remote.newLink()
                print("URL: \(remote.url ?? "none")")
            })
        }
        if let time = options.sleepAt {
            due.append(TimedAction(at: time, what: "the Mac going to sleep") {
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
            })
        }
        if let time = options.endMeetingAt {
            due.append(TimedAction(at: time, what: "the meeting ending") { [self] in meetings.stopRecording() })
        }
        if let time = options.turnOffAt {
            due.append(TimedAction(at: time, what: "the person turning it off") { [self] in remote.turnOff() })
        }
        let begun = ContinuousClock.now
        for action in due.sorted(by: { $0.at < $1.at }) {
            let wait = Duration.seconds(action.at) - (ContinuousClock.now - begun)
            if wait > .zero { try? await Task.sleep(for: wait) }
            if Task.isCancelled { return }
            note("event: \(action.what)")
            action.act()
        }
    }

    // MARK: Output

    private func check(_ what: String, _ holds: Bool) {
        print("check:             \(holds ? "ok  " : "FAIL") \(what)")
        if !holds { problems.append(what) }
    }

    private func note(_ text: String) {
        let elapsed = ContinuousClock.now - started
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        print(String(format: "[%6.2f s] ", seconds) + text)
        fflush(stdout)
    }

    private func wait(_ what: String, timeout: Duration = .seconds(20), until condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw MeetingRemoteError("timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    /// Whether a TCP connection to `host:port` is accepted, tried for up to two seconds.
    nonisolated static func canConnect(host: String, port: UInt16) -> Bool {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { return false }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        return result == 0
    }
}
