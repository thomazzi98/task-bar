import Foundation

/// Who may connect to the remote view, and for how long they may take to say what they want.
///
/// A connection starts as *pending*: it has sent nothing that is a request yet. It becomes
/// *streaming* once it has asked for the event stream with the right token. Both are counted and
/// capped, and a pending one that has not finished its request in time is cut, so a stranger who
/// opens connections and says nothing cannot fill the server and keep the phone out. It takes no
/// clock and no sockets, so the rules can be tested with a thousand of them.
public struct RemoteConnectionBook: Sendable {
    public struct Limits: Equatable, Sendable {
        /// Connections that have not yet sent a whole request, all together.
        public var maxPending = 16
        /// ... and from any one address. A phone's browser opens a few sockets at once and leaves some
        /// of them quiet, so this is more than the one or two it needs.
        public var maxPendingPerSource = 4
        /// Readers of the event stream. The card says how many there are.
        public var maxStreaming = 4
        /// How long a connection has to send its request.
        public var requestTimeout: TimeInterval = 5

        public init() {}
    }

    public enum Admission: Equatable, Sendable {
        case accepted
        case refused
    }

    public let limits: Limits

    private struct Pending {
        var source: String
        var since: TimeInterval
    }

    private var pending: [Int: Pending] = [:]
    private var streaming: Set<Int> = []

    public init(limits: Limits = Limits()) {
        self.limits = limits
    }

    public var pendingCount: Int { pending.count }
    public var streamingCount: Int { streaming.count }
    public var isEmpty: Bool { pending.isEmpty && streaming.isEmpty }

    /// A connection arrived from `source` (an address, as text).
    public mutating func opened(_ id: Int, from source: String, at now: TimeInterval) -> Admission {
        guard pending.count < limits.maxPending,
              pending.values.filter({ $0.source == source }).count < limits.maxPendingPerSource
        else { return .refused }
        pending[id] = Pending(source: source, since: now)
        return .accepted
    }

    /// The connection asked for the event stream with the right token. Refused when the readers
    /// are already as many as the view serves, and the connection stays pending until it is closed.
    public mutating func startStreaming(_ id: Int) -> Admission {
        guard pending[id] != nil, streaming.count < limits.maxStreaming else { return .refused }
        pending[id] = nil
        streaming.insert(id)
        return .accepted
    }

    /// The connection has been answered (a page, a 404) and is on its way out, or has ended.
    public mutating func closed(_ id: Int) {
        pending[id] = nil
        streaming.remove(id)
    }

    /// Takes out the pending connections that have had `requestTimeout` and returns them, for the
    /// caller to close.
    public mutating func expired(at now: TimeInterval) -> [Int] {
        let late = pending.filter { now - $0.value.since >= limits.requestTimeout }.map(\.key).sorted()
        for id in late { pending[id] = nil }
        return late
    }

    /// The streaming connections, for the caller to write to or close.
    public var streamingIDs: [Int] { streaming.sorted() }
}
