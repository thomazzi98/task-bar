import AppKit
import Observation
import TaskBarCore

/// "Show answers on another device": turns the remote view on for the meeting that is recording,
/// and off again.
///
/// It is off until the person turns it on, for one meeting at a time. While it is on it reads the
/// meeting's answers from `MeetingsViewModel` (the same observation the panel's own views use, so
/// the meeting code is untouched) and hands them to the server. It turns itself off when the meeting
/// ends or is replaced, when the Mac goes to sleep, and when the network address it was given
/// changes. Nothing here runs, listens or watches while it is off.
@MainActor
@Observable
final class MeetingRemoteViewModel {
    enum Phase: Equatable {
        case off
        /// The listener has been asked for and has not said yet.
        case starting
        case on
    }

    private(set) var phase = Phase.off
    /// What a phone opens, and what the QR code holds. Nil unless `phase` is `.on`.
    private(set) var url: String?
    /// How many devices are reading now.
    private(set) var readers = 0
    /// Why it is off, when it went off by itself or could not start. Cleared the next time it is turned on.
    private(set) var problem: RemoteProblem?

    var isOn: Bool { phase != .off }

    /// A meeting is recording, so there are answers to show somewhere else.
    var isAvailable: Bool { meetings.isAvailable && meetings.phase.isLive && !meetings.isStopping }

    @ObservationIgnored private unowned let meetings: MeetingsViewModel
    @ObservationIgnored private var server: MeetingRemoteServer?
    @ObservationIgnored private var networkWatcher: NetworkChangeWatcher?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var sleepObserver: NSObjectProtocol?
    @ObservationIgnored private var token = ""
    @ObservationIgnored private var address = ""
    @ObservationIgnored private var port: UInt16 = 0
    @ObservationIgnored private var meetingIdentity: ObjectIdentifier?
    /// Counts the times it was turned on, so what a turned-off run left behind cannot touch the next.
    @ObservationIgnored private var run = 0
    /// The answer made from each card, so a card that did not change is not converted again every
    /// time another one streams a word.
    @ObservationIgnored private var converted: [UUID: (card: AnswerCard, answer: RemoteAnswer)] = [:]

    init(meetings: MeetingsViewModel) {
        self.meetings = meetings
    }

    // MARK: Turning on and off

    /// Starts the server for the meeting that is recording, on a new link.
    func turnOn() {
        guard phase == .off, isAvailable else { return }
        problem = nil
        let interfaces = NetworkInterfaces.current()
        guard let interface = RemoteAddress.best(from: interfaces) else {
            problem = RemoteAddress.problem(whenNoneIn: interfaces)
            return
        }

        run += 1
        let thisRun = run
        address = interface.address
        token = RemoteToken.generate()
        meetingIdentity = meetings.session.map(ObjectIdentifier.init)
        phase = .starting

        let server = MeetingRemoteServer()
        self.server = server
        tasks.append(Task { [weak self] in
            for await update in server.updates { self?.handle(update, run: thisRun) }
        })
        let watcher = NetworkChangeWatcher()
        networkWatcher = watcher
        tasks.append(Task { [weak self] in
            for await moved in watcher.changes { self?.networkMayHaveChanged(run: thisRun, moved: moved) }
        })
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop(because: .sleep, problem: .sleep) }
        }

        server.start(address: address, token: token)
        server.publish(answers())
        track(run: thisRun)
        Log.meeting.info("remote view turned on")
    }

    /// The person turned it off. Whoever is reading is told, and the port is closed.
    func turnOff() {
        stop(because: .turnedOff, problem: nil)
    }

    /// A new link: the old one stops working at once and whoever was reading with it is let go.
    func newLink() {
        guard phase == .on, let server else { return }
        token = RemoteToken.generate()
        server.replaceToken(token)
        url = RemoteLink.url(address: address, port: port, token: token)
        meetings.showToast("New link made")
        Log.meeting.info("remote view link replaced")
    }

    func copyLink() {
        guard let url else { return }
        Opener.copyToPasteboard(url)
        meetings.showToast("Link copied")
    }

    private func stop(because reason: RemoteEndReason, problem: RemoteProblem?) {
        guard phase != .off else { return }
        server?.stop(because: reason)
        tearDown()
        self.problem = problem
        Log.meeting.info("remote view turned off")
    }

    private func tearDown() {
        run += 1
        for task in tasks { task.cancel() }
        tasks = []
        networkWatcher?.stop()
        networkWatcher = nil
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        sleepObserver = nil
        server = nil
        phase = .off
        url = nil
        readers = 0
        converted = [:]
    }

    // MARK: What the server says

    private func handle(_ update: MeetingRemoteServer.Update, run: Int) {
        guard run == self.run else { return }
        switch update {
        case .listening(let port):
            self.port = port
            url = RemoteLink.url(address: address, port: port, token: token)
            phase = .on
        case .failed(let reason):
            tearDown()
            problem = reason
            Log.meeting.error("remote view could not run")
        case .readers(let count):
            readers = count
        }
    }

    /// `moved`: the report describes another network than the one before it (other interfaces or
    /// gateways), which can hand out the very same address, so the address alone cannot tell.
    private func networkMayHaveChanged(run: Int, moved: Bool) {
        guard run == self.run, phase != .off else { return }
        // Any report arrives, including ones that touch nothing here: only these two things matter.
        if moved || RemoteAddress.best(from: NetworkInterfaces.current())?.address != address {
            stop(because: .networkChanged, problem: .networkChanged)
        }
    }

    // MARK: The meeting

    /// Looks at the meeting's answers whenever they change, and again after each one: the
    /// observation fires once.
    private func track(run: Int) {
        withObservationTracking {
            _ = meetings.cards
            _ = meetings.phase
            _ = meetings.session
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.run == run, self.phase != .off else { return }
                self.meetingChanged()
                if self.phase != .off { self.track(run: run) }
            }
        }
    }

    private func meetingChanged() {
        guard meetings.phase.isLive, meetings.session.map(ObjectIdentifier.init) == meetingIdentity else {
            stop(because: .meetingEnded, problem: nil)
            return
        }
        server?.publish(answers())
    }

    private func answers() -> [RemoteAnswer] {
        let cards = meetings.cards
        var next: [UUID: (card: AnswerCard, answer: RemoteAnswer)] = [:]
        let answers = cards.map { card -> RemoteAnswer in
            if let known = converted[card.id], known.card == card {
                next[card.id] = known
                return known.answer
            }
            let answer = RemoteAnswer(card: card)
            next[card.id] = (card, answer)
            return answer
        }
        converted = next
        return answers
    }

    // MARK: Preview

    /// Fills the model with sample content, without starting anything. Used only by the snapshot
    /// renderer.
    func applyPreview(phase: Phase, url: String? = nil, readers: Int = 0, problem: RemoteProblem? = nil) {
        self.phase = phase
        self.url = url
        self.readers = readers
        self.problem = problem
    }
}
