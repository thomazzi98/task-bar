import Foundation

/// A network interface of this Mac with one IPv4 address, as the system lists them.
public struct RemoteInterface: Equatable, Sendable {
    public var name: String
    public var address: String
    public var isUp: Bool

    public init(name: String, address: String, isUp: Bool = true) {
        self.name = name
        self.address = address
        self.isUp = isUp
    }
}

/// Picks the address a phone on the same network can reach this Mac at.
public enum RemoteAddress {
    /// The four numbers of an IPv4 address, or nil when `text` is not one.
    public static func octets(of text: String) -> [Int]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber),
                  let value = Int(part), value <= 255
            else { return nil }
            octets.append(value)
        }
        return octets
    }

    /// 127.0.0.0/8 and 0.0.0.0, which reach only this Mac.
    public static func isLoopbackOrUnspecified(_ octets: [Int]) -> Bool {
        octets[0] == 127 || octets == [0, 0, 0, 0]
    }

    /// 169.254.0.0/16: what an interface gives itself when it found no network. Nothing else can
    /// be expected to reach it.
    public static func isLinkLocal(_ octets: [Int]) -> Bool {
        octets[0] == 169 && octets[1] == 254
    }

    /// 10/8, 172.16/12 and 192.168/16: the addresses a home or office network hands out.
    public static func isPrivate(_ octets: [Int]) -> Bool {
        octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1])) || (octets[0] == 192 && octets[1] == 168)
    }

    /// The interface to show, or nil when there is none worth showing.
    ///
    /// Only a wired or Wi-Fi interface (`en…`) that is up is considered: a tunnel, a virtual switch
    /// for a container or a peer-to-peer link is not a network a phone sits on. And only a private
    /// address (10/8, 172.16/12, 192.168/16) is ever offered: a public one is reachable from the
    /// internet, a carrier-grade NAT one (100.64/10) is shared with strangers, and loopback and
    /// link-local ones reach no phone. When that leaves nothing, the card says why (see
    /// `problem(whenNoneIn:)`) instead of showing a link that promises "the same Wi-Fi". `en0`,
    /// which is Wi-Fi on a laptop, beats the rest.
    public static func best(from interfaces: [RemoteInterface]) -> RemoteInterface? {
        let candidates = interfaces.compactMap { interface -> (RemoteInterface, Int)? in
            guard isCandidate(interface), let octets = octets(of: interface.address), isPrivate(octets) else { return nil }
            return (interface, interface.name == "en0" ? 0 : 1)
        }
        // Equal ranks go to the lower interface number, so the answer does not depend on the order
        // the system listed them in.
        return candidates.min { first, second in
            if first.1 != second.1 { return first.1 < second.1 }
            if first.0.name != second.0.name { return first.0.name.localizedStandardCompare(second.0.name) == .orderedAscending }
            return first.0.address < second.0.address
        }?.0
    }

    /// Why `best` found nothing: the Mac is on a network but its address is not a private one, or
    /// it has no network address at all.
    public static func problem(whenNoneIn interfaces: [RemoteInterface]) -> RemoteProblem {
        let hasAddressThatIsNotPrivate = interfaces.contains { interface in
            guard isCandidate(interface), let octets = octets(of: interface.address) else { return false }
            return !isLoopbackOrUnspecified(octets) && !isLinkLocal(octets) && !isPrivate(octets)
        }
        return hasAddressThatIsNotPrivate ? .addressNotPrivate : .noAddress
    }

    private static func isCandidate(_ interface: RemoteInterface) -> Bool {
        interface.isUp && isEthernetOrWiFi(interface.name)
    }

    private static func isEthernetOrWiFi(_ name: String) -> Bool {
        name.hasPrefix("en") && name.dropFirst(2).allSatisfy(\.isNumber) && name.count > 2
    }
}
