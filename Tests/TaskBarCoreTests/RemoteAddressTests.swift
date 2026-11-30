import Foundation
import Testing
@testable import TaskBarCore

@Suite("Remote view: the address to show")
struct RemoteAddressTests {
    private func pick(_ interfaces: [(String, String)], isUp: Bool = true) -> String? {
        RemoteAddress.best(from: interfaces.map { RemoteInterface(name: $0.0, address: $0.1, isUp: isUp) })?.address
    }

    @Test func prefersTheWiFiInterfaceWithAPrivateAddress() {
        #expect(pick([("lo0", "127.0.0.1"), ("en1", "10.0.0.7"), ("en0", "192.168.0.12")]) == "192.168.0.12")
        #expect(pick([("en0", "192.168.0.12"), ("en5", "10.1.2.3")]) == "192.168.0.12")
    }

    @Test func neverChoosesLoopbackOrLinkLocal() {
        #expect(pick([("lo0", "127.0.0.1")]) == nil)
        #expect(pick([("en0", "127.0.0.1")]) == nil)
        #expect(pick([("en0", "169.254.17.200")]) == nil)
        #expect(pick([("en0", "0.0.0.0")]) == nil)
        // A real address wins over a link-local one on a better-ranked interface.
        #expect(pick([("en0", "169.254.17.200"), ("en1", "192.168.1.9")]) == "192.168.1.9")
    }

    @Test func ignoresInterfacesThatAreNotAWirelessOrWiredNetwork() {
        #expect(pick([("utun3", "10.8.0.2"), ("bridge100", "192.168.64.1"), ("awdl0", "10.0.0.1"), ("llw0", "10.0.0.2"), ("gif0", "10.0.0.3")]) == nil)
        #expect(pick([("utun3", "10.8.0.2"), ("en0", "192.168.0.12")]) == "192.168.0.12")
        #expect(pick([("en", "192.168.0.12"), ("enx", "192.168.0.13"), ("en0a", "192.168.0.14")]) == nil)
    }

    @Test func onlyAPrivateAddressIsEverOffered() {
        // A public address is reachable from the internet, and "the same Wi-Fi" would be untrue of it.
        #expect(pick([("en0", "203.0.113.9"), ("en1", "192.168.1.5")]) == "192.168.1.5")
        #expect(pick([("en0", "203.0.113.9")]) == nil)
        #expect(pick([("en0", "8.8.8.8"), ("en1", "1.1.1.1")]) == nil)
        // Carrier-grade NAT (100.64.0.0/10) is shared with strangers and is not private either.
        #expect(pick([("en0", "100.64.0.7")]) == nil)
        #expect(pick([("en0", "100.127.255.254")]) == nil)
        #expect(pick([("en0", "100.64.0.7"), ("en1", "10.0.0.4")]) == "10.0.0.4")
        // The edges of the three private ranges, and the addresses just outside them.
        for address in ["10.0.0.0", "10.255.255.255", "172.16.0.0", "172.31.255.255", "192.168.0.0", "192.168.255.255"] {
            #expect(pick([("en0", address)]) == address, "\(address)")
        }
        for address in ["9.255.255.255", "11.0.0.0", "172.15.255.255", "172.32.0.0", "192.167.255.255", "192.169.0.0"] {
            #expect(pick([("en0", address)]) == nil, "\(address)")
        }
    }

    @Test func saysWhyNothingWasOffered() {
        func why(_ interfaces: [(String, String)], isUp: Bool = true) -> RemoteProblem {
            RemoteAddress.problem(whenNoneIn: interfaces.map { RemoteInterface(name: $0.0, address: $0.1, isUp: isUp) })
        }
        // On a network, with an address that is not private: that is what the card says.
        #expect(why([("en0", "203.0.113.9")]) == .addressNotPrivate)
        #expect(why([("lo0", "127.0.0.1"), ("en0", "100.64.0.7")]) == .addressNotPrivate)
        // No network at all, or only what reaches no phone: there is no address to speak of.
        #expect(why([]) == .noAddress)
        #expect(why([("lo0", "127.0.0.1")]) == .noAddress)
        #expect(why([("en0", "169.254.17.200")]) == .noAddress)
        #expect(why([("en0", "203.0.113.9")], isUp: false) == .noAddress)
        // A tunnel's public address is not the network a phone sits on.
        #expect(why([("utun3", "203.0.113.9")]) == .noAddress)
    }

    @Test func aDownInterfaceIsNotChosen() {
        #expect(pick([("en0", "192.168.0.12")], isUp: false) == nil)
        let mixed = [RemoteInterface(name: "en0", address: "192.168.0.12", isUp: false), RemoteInterface(name: "en1", address: "10.0.0.4")]
        #expect(RemoteAddress.best(from: mixed)?.address == "10.0.0.4")
    }

    @Test func theAnswerDoesNotDependOnTheOrderTheSystemListedThem() {
        let all = [("en2", "10.0.0.2"), ("en10", "10.0.0.10"), ("en1", "10.0.0.1")]
        #expect(pick(all) == "10.0.0.1")
        #expect(pick(all.reversed()) == "10.0.0.1")
        #expect(pick([("en0", "192.168.0.9"), ("en0", "192.168.0.3")]) == "192.168.0.3")
    }

    @Test func recognisesThePrivateRanges() {
        func isPrivate(_ text: String) -> Bool { RemoteAddress.octets(of: text).map(RemoteAddress.isPrivate) ?? false }
        #expect(isPrivate("10.0.0.1"))
        #expect(isPrivate("10.255.255.255"))
        #expect(isPrivate("172.16.0.1"))
        #expect(isPrivate("172.31.255.255"))
        #expect(!isPrivate("172.15.0.1"))
        #expect(!isPrivate("172.32.0.1"))
        #expect(isPrivate("192.168.0.1"))
        #expect(!isPrivate("192.169.0.1"))
        #expect(!isPrivate("100.64.0.1"))
        #expect(!isPrivate("8.8.8.8"))
    }

    @Test func parsesOnlyRealIPv4Addresses() {
        #expect(RemoteAddress.octets(of: "192.168.0.12") == [192, 168, 0, 12])
        for bad in ["", "1.2.3", "1.2.3.4.5", "256.1.1.1", "1.2.3.-4", "a.b.c.d", "1..2.3", "fe80::1", "1.2.3.4 ", "0x7f.0.0.1", "1234.1.1.1", "\u{0661}.0.0.1"] {
            #expect(RemoteAddress.octets(of: bad) == nil, "\(bad)")
        }
    }

    @Test func buildsTheLinkAndCountsTheReaders() {
        #expect(RemoteLink.url(address: "192.168.0.12", port: 51234, token: "tok") == "http://192.168.0.12:51234/k/tok")
        #expect(RemoteLink.readers(0) == "No device connected yet")
        #expect(RemoteLink.readers(1) == "1 device connected")
        #expect(RemoteLink.readers(3) == "3 devices connected")
    }

    @Test func everyProblemSaysWhatHappenedWithoutPromisingAnything() {
        let problems: [RemoteProblem] = [.noAddress, .addressNotPrivate, .couldNotListen(detail: nil), .couldNotListen(detail: "address in use"), .networkChanged, .sleep]
        for problem in problems {
            let text = problem.message.lowercased()
            #expect(!text.isEmpty)
            #expect(!text.contains("secure"))
            // Nothing claims the view is private. The one problem that talks about the network's
            // address being a private one is saying that it is not.
            if problem != .addressNotPrivate { #expect(!text.contains("private")) }
        }
        #expect(RemoteProblem.addressNotPrivate.message == "This Mac's network address is not a private one, so the answers are not offered here.")
        #expect(RemoteProblem.couldNotListen(detail: "address in use").message.contains("address in use"))
        #expect(RemoteProblem.couldNotListen(detail: nil).message.contains("incoming connections"))
    }
}
