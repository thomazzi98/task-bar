import Foundation
import Network
import TaskBarCore

/// The tiny HTTP server behind "Show answers on another device": one page and one event stream, on
/// one address of this Mac, for one meeting.
///
/// It exists only between `start` and `stop`. It listens on the Mac's Wi-Fi or Ethernet address and
/// nowhere else (not on every interface, not on loopback), on a port the system picks, and opens
/// nothing on the router and advertises nothing. What it accepts, answers and refuses is decided by
/// the pure types in `TaskBarCore/Meetings/Remote`; this class only moves bytes.
///
/// Not actor-isolated, and every closure it gives the system is formed here: Network.framework calls
/// them on `queue`. Everything below the constants is touched on `queue` only.
final class MeetingRemoteServer: @unchecked Sendable {
    enum Update: Sendable, Equatable {
        case listening(port: UInt16)
        case failed(RemoteProblem)
        /// How many devices are reading, whenever it changes.
        case readers(Int)
    }

    /// What the server tells whoever owns it. Read on the main actor by the view model.
    let updates: AsyncStream<Update>

    /// The most a reader may have waiting to be sent before it is cut: a phone that stopped reading
    /// must not make the Mac hold the answers of a long meeting for it.
    private static let maxOutstandingBytes = 256 * 1024
    /// How often a quiet stream says it is still there, which is also how a dead connection is found.
    private static let pingInterval: TimeInterval = 15
    /// How often pending connections are checked against their time limit, while there are any.
    private static let sweepInterval: TimeInterval = 2
    /// How long a connection that is being closed gets to send what it has left before it is cut.
    private static let hardCloseDelay: DispatchTimeInterval = .seconds(2)

    private let continuation: AsyncStream<Update>.Continuation
    private let queue = DispatchQueue(label: "io.github.thomazzi98.taskbar.remote-view")

    private final class Client {
        let id: Int
        let connection: NWConnection
        var parser = RemoteRequestParser()
        var isStreaming = false
        /// The reply is on its way and the connection closes after it: nothing more is read.
        var isFinishing = false
        var outstanding = 0
        var receivedWhileStreaming = 0

        init(id: Int, connection: NWConnection) {
            self.id = id
            self.connection = connection
        }
    }

    private var listener: NWListener?
    private var router = RemoteRouter(token: "")
    private var feed = RemoteFeed()
    private var book = RemoteConnectionBook()
    private var clients: [Int: Client] = [:]
    private var nextID = 0
    private var timer: DispatchSourceTimer?
    private var timerInterval: TimeInterval = 0
    private var lastPing = ProcessInfo.processInfo.systemUptime
    private var lastReaders = 0
    private var isRunning = false

    init() {
        (updates, continuation) = AsyncStream<Update>.makeStream(bufferingPolicy: .unbounded)
    }

    // MARK: Control

    /// Starts listening on `address`, a local IPv4 address of this Mac, and answers only to `token`.
    func start(address: String, token: String) {
        queue.async { [self] in
            guard !isRunning else { return }
            guard let ipv4 = IPv4Address(address) else { return fail(.noAddress) }
            let parameters = Self.parameters(boundTo: ipv4)
            let made: NWListener
            do {
                made = try NWListener(using: parameters)
            } catch {
                return fail(.couldNotListen(detail: Self.describe(error)))
            }
            isRunning = true
            router = RemoteRouter(token: token)
            listener = made
            made.stateUpdateHandler = { [weak self] state in self?.listenerChanged(state) }
            made.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            made.start(queue: queue)
        }
    }

    /// Shows the page the answers as they are now, and everyone reading as they change.
    func publish(_ answers: [RemoteAnswer]) {
        queue.async { [self] in
            guard isRunning else { return }
            let events = feed.update(with: answers)
            guard !events.isEmpty else { return }
            let bytes = events.reduce(into: Data()) { $0.append($1.frame) }
            for id in book.streamingIDs { if let client = clients[id] { stream(bytes, to: client) } }
        }
    }

    /// The old link stops working at once, and everyone who was reading with it is told and let go.
    func replaceToken(_ token: String) {
        queue.async { [self] in
            guard isRunning else { return }
            router = RemoteRouter(token: token)
            for id in book.streamingIDs { if let client = clients[id] { end(client, because: .newLink) } }
        }
    }

    /// Stops listening, tells everyone reading why, and closes the port.
    func stop(because reason: RemoteEndReason) {
        queue.async { [self] in
            guard isRunning else { return }
            isRunning = false
            listener?.stateUpdateHandler = nil
            listener?.newConnectionHandler = nil
            listener?.cancel()
            listener = nil
            for client in Array(clients.values) {
                // One already being closed has its own hard close waiting.
                if client.isFinishing { continue }
                if client.isStreaming { end(client, because: reason) } else { drop(client.id) }
            }
            timer?.cancel()
            timer = nil
            feed = RemoteFeed()
            continuation.finish()
        }
    }

    // MARK: Listener

    private static func parameters(boundTo address: IPv4Address) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        // A phone that went to sleep or left the Wi-Fi never says goodbye. Keep-alives find it in
        // about half a minute, so it does not hold one of the four places for the whole meeting.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 15
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        // Not over Bluetooth or Wi-Fi Direct, and not on any address but the one that was chosen.
        parameters.includePeerToPeer = false
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(address), port: .any)
        return parameters
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            if let port = listener?.port?.rawValue { continuation.yield(.listening(port: port)) }
        case .failed(let error):
            fail(.couldNotListen(detail: Self.describe(error)))
        case .waiting(let error):
            // The address cannot be listened on now (the interface went away, or macOS has not
            // allowed it). Waiting would leave a card that says "on" for a link that does not work.
            fail(.couldNotListen(detail: Self.describe(error)))
        case .setup, .cancelled:
            break
        @unknown default:
            break
        }
    }

    private func fail(_ problem: RemoteProblem) {
        continuation.yield(.failed(problem))
        isRunning = false
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        for id in Array(clients.keys) { drop(id) }
        timer?.cancel()
        timer = nil
        continuation.finish()
    }

    private static func describe(_ error: Error) -> String? {
        if case .posix(let code) = error as? NWError {
            return String(cString: strerror(code.rawValue)).lowercased()
        }
        return nil
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        let id = nextID
        nextID += 1
        guard isRunning, book.opened(id, from: Self.source(of: connection), at: Self.now) == .accepted else {
            connection.cancel()
            return
        }
        let client = Client(id: id, connection: connection)
        clients[id] = client
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.drop(id)
            default: break
            }
        }
        connection.start(queue: queue)
        receive(client)
        armIfNeeded()
    }

    private static func source(of connection: NWConnection) -> String {
        if case .hostPort(let host, _) = connection.endpoint { return "\(host)" }
        return "unknown"
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func receive(_ client: Client) {
        let id = client.id
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] data, _, isComplete, error in
            self?.received(id, data: data, isComplete: isComplete, failed: error != nil)
        }
    }

    private func received(_ id: Int, data: Data?, isComplete: Bool, failed: Bool) {
        guard let client = clients[id], !client.isFinishing else { return }
        if let data, !data.isEmpty {
            if client.isStreaming {
                // A reader has nothing to say. A little noise is let through, a lot ends it.
                client.receivedWhileStreaming += data.count
                if client.receivedWhileStreaming > RemoteRequestParser.maxHeadBytes { return drop(id) }
            } else {
                switch client.parser.feed(data) {
                case .needMore: break
                case .rejected(let reason): return finish(client, with: RemoteResponse.rejection(reason))
                case .request(let request): return respond(to: client, request)
                }
            }
        }
        if failed || isComplete { return drop(id) }
        receive(client)
    }

    private func respond(to client: Client, _ request: RemoteRequest) {
        switch router.route(request) {
        case .page: finish(client, with: RemoteResponse.page(nonce: RemoteResponse.nonce()))
        case .ping: finish(client, with: RemoteResponse.noContent())
        case .notFound: finish(client, with: RemoteResponse.notFound())
        case .methodNotAllowed: finish(client, with: RemoteResponse.methodNotAllowed())
        case .events:
            guard book.startStreaming(client.id) == .accepted else { return finish(client, with: RemoteResponse.busy()) }
            client.isStreaming = true
            stream(RemoteResponse.eventStreamHead() + RemoteEventStream.opening + feed.snapshot.frame, to: client)
            receive(client)
            reportReaders()
        }
    }

    // MARK: Sending

    /// Sends the last bytes of a connection, then closes it.
    ///
    /// The send's completion is how a connection normally ends, but it never comes for a reader that
    /// stopped reading while its buffers are full. So the connection is also closed, whatever is
    /// left unsent, after `hardCloseDelay`, and the book lets it go now: it no longer holds one of
    /// the four places or counts as a reader while it waits to be cut.
    private func finish(_ client: Client, with bytes: Data) {
        client.isFinishing = true
        let id = client.id
        let connection = client.connection
        connection.send(content: bytes, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.drop(id)
        })
        // Captures the connection and not `self`: the owner lets go of this object right after `stop`,
        // and the connection must still be closed. `forceCancel`, because `cancel` closes politely, which
        // for a reader that is not reading waits for the bytes it will not take (measured: the socket
        // stayed open, with its send queue full, until the process ended).
        queue.asyncAfter(deadline: .now() + Self.hardCloseDelay) { [connection] in connection.forceCancel() }
        forget(id)
    }

    /// Tells a reader why it is being let go, and closes the connection.
    private func end(_ client: Client, because reason: RemoteEndReason) {
        guard !client.isFinishing else { return }
        finish(client, with: RemoteEvent.ended(reason).frame)
    }

    private func stream(_ bytes: Data, to client: Client) {
        guard !client.isFinishing else { return }
        client.outstanding += bytes.count
        if client.outstanding > Self.maxOutstandingBytes { return drop(client.id) }
        let id = client.id
        let count = bytes.count
        client.connection.send(content: bytes, completion: .contentProcessed { [weak self] error in
            guard let self, let client = self.clients[id] else { return }
            client.outstanding -= count
            if error != nil { self.drop(id) }
        })
    }

    private func drop(_ id: Int) {
        guard let client = clients.removeValue(forKey: id) else { return }
        client.connection.stateUpdateHandler = nil
        // Bytes it never took mean it is not reading, and a polite close would wait for it to, for as
        // long as it stays that way: a reader cut for holding too much kept its socket open, with the
        // send queue full, until the process ended.
        if client.outstanding > 0 { client.connection.forceCancel() } else { client.connection.cancel() }
        forget(id)
    }

    /// The book stops counting the connection, which may still be open for a moment.
    private func forget(_ id: Int) {
        book.closed(id)
        reportReaders()
        if book.isEmpty {
            timer?.cancel()
            timer = nil
        }
    }

    private func reportReaders() {
        guard book.streamingCount != lastReaders else { return }
        lastReaders = book.streamingCount
        continuation.yield(.readers(lastReaders))
    }

    // MARK: Time

    /// One timer, and only while there is a connection to watch: it cuts a connection that has not
    /// finished its request, and keeps a quiet stream saying it is alive. With nobody connected,
    /// nothing of this runs. A connection that arrives while it is waiting does not move it, or a
    /// client that kept connecting could keep the others from ever being cut.
    private func armIfNeeded() {
        // A timer that is waiting for the quiet stream's ping is too slow for a connection that has
        // just arrived and has five seconds.
        if timer != nil, timerInterval > Self.sweepInterval, book.pendingCount > 0 {
            timer?.cancel()
            timer = nil
        }
        guard timer == nil, isRunning, !book.isEmpty else { return }
        let interval = book.pendingCount > 0 ? Self.sweepInterval : Self.pingInterval
        timerInterval = interval
        let next = DispatchSource.makeTimerSource(queue: queue)
        next.schedule(deadline: .now() + interval, leeway: .milliseconds(500))
        next.setEventHandler { [weak self] in self?.tick() }
        next.resume()
        timer = next
    }

    private func tick() {
        timer?.cancel()
        timer = nil
        let now = Self.now
        for id in book.expired(at: now) { drop(id) }
        if now - lastPing >= Self.pingInterval - 1 {
            lastPing = now
            let ping = RemoteEvent.ping.frame
            for id in book.streamingIDs { if let client = clients[id] { stream(ping, to: client) } }
        }
        armIfNeeded()
    }
}
