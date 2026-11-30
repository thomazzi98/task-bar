import Foundation

/// What identifies the network the Mac is on, as far as the remote view cares: which interfaces the
/// system can use and which gateways it would send traffic through. Another Wi-Fi, a cable moved to
/// another switch or a router that was replaced changes it, even when the router happens to hand the
/// Mac the very same address.
public struct RemoteNetworkFingerprint: Equatable, Sendable {
    public var interfaces: [String]
    public var gateways: [String]

    /// Both lists are put in order, and an entry listed twice counts once (the system lists a Wi-Fi
    /// interface twice), so how the system happened to list them makes no difference.
    public init(interfaces: [String], gateways: [String]) {
        self.interfaces = Set(interfaces).sorted()
        self.gateways = Set(gateways).sorted()
    }
}

/// Remembers the last network the Mac was on and says when a new report is a different one.
///
/// The first report is only remembered: the system reports the current network as soon as it is
/// asked, and that is the one the link was made for, not a change.
public struct RemoteNetworkWatch: Sendable {
    private var last: RemoteNetworkFingerprint?

    public init() {}

    /// Whether `fingerprint` differs from the previous report. Never true for the first.
    public mutating func report(_ fingerprint: RemoteNetworkFingerprint) -> Bool {
        defer { last = fingerprint }
        guard let last else { return false }
        return last != fingerprint
    }
}
