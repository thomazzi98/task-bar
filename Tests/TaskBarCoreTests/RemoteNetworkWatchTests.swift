import Foundation
import Testing
@testable import TaskBarCore

@Suite("Remote view: the network it was made for")
struct RemoteNetworkWatchTests {
    /// What each report in turn says about the network: whether it is another one than the report before.
    private func changes(_ reports: [([String], [String])]) -> [Bool] {
        var watch = RemoteNetworkWatch()
        return reports.map { watch.report(RemoteNetworkFingerprint(interfaces: $0.0, gateways: $0.1)) }
    }

    @Test func theFirstReportIsTheNetworkItWasMadeForAndNotAChange() {
        #expect(changes([(["en0"], ["192.168.0.1"])]) == [false])
    }

    @Test func aReportThatSaysTheSameThingIsNotAChange() {
        let same = (["en0"], ["192.168.0.1"])
        #expect(changes(Array(repeating: same, count: 6)) == Array(repeating: false, count: 6))
    }

    @Test func theOrderTheSystemListsThemInIsNotAChange() {
        #expect(changes([(["en0", "en5"], ["192.168.0.1", "10.0.0.1"]), (["en5", "en0"], ["10.0.0.1", "192.168.0.1"])]) == [false, false])
    }

    @Test func anEntryListedTwiceIsTheSameAsOnce() {
        #expect(changes([(["en0", "en0"], ["192.168.0.1"]), (["en0"], ["192.168.0.1", "192.168.0.1"])]) == [false, false])
    }

    @Test func anotherRouterBehindTheSameAddressIsAChange() {
        // Moving to another Wi-Fi that hands out the same 192.168.0.12: the address is the same and
        // the network is not.
        #expect(changes([(["en0"], ["192.168.0.1"]), (["en0"], ["192.168.0.254"])]) == [false, true])
    }

    @Test func aDifferentSetOfInterfacesIsAChange() {
        #expect(changes([(["en0"], ["192.168.0.1"]), (["en0", "en7"], ["192.168.0.1"]), (["en7"], ["192.168.0.1"])]) == [false, true, true])
    }

    @Test func losingTheGatewayIsAChange() {
        #expect(changes([(["en0"], ["192.168.0.1"]), (["en0"], [])]) == [false, true])
    }

    @Test func eachReportIsComparedWithTheOneBeforeIt() {
        let first = (["en0"], ["192.168.0.1"])
        let second = (["en0"], ["10.0.0.1"])
        // Another network, then the same report again (not another change), then back.
        #expect(changes([first, second, second, first]) == [false, true, false, true])
    }
}
