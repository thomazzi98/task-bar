import Foundation
import Testing
@testable import TaskBarCore

@Suite("Remote view: who may connect")
struct RemoteConnectionBookTests {
    @Test func acceptsUpToTheLimitOfPendingConnections() {
        var book = RemoteConnectionBook()
        var accepted = 0
        for id in 0..<20 where book.opened(id, from: "10.0.0.\(id)", at: 0) == .accepted { accepted += 1 }
        #expect(accepted == book.limits.maxPending)
        #expect(book.pendingCount == book.limits.maxPending)
    }

    @Test func oneAddressCannotTakeAllTheSlots() {
        var book = RemoteConnectionBook()
        var accepted = 0
        for id in 0..<50 where book.opened(id, from: "10.0.0.99", at: 0) == .accepted { accepted += 1 }
        #expect(accepted == book.limits.maxPendingPerSource)
        // Someone else still gets in.
        #expect(book.opened(100, from: "10.0.0.5", at: 0) == .accepted)
    }

    @Test func aThousandSlowClientsAreHeldToTheLimitAndCutOffInTime() {
        var book = RemoteConnectionBook()
        var now: TimeInterval = 0
        var cut = 0
        var peak = 0
        // Each second a hundred new clients arrive from a hundred addresses and none of them ever
        // finishes its request. Ten seconds, a thousand clients.
        for second in 0..<10 {
            for client in 0..<100 {
                _ = book.opened(second * 100 + client, from: "172.16.\(second).\(client)", at: now)
                peak = max(peak, book.pendingCount)
            }
            now += 1
            cut += book.expired(at: now).count
        }
        #expect(peak <= book.limits.maxPending)
        #expect(cut > 0)
        // Nothing stays past its time.
        cut += book.expired(at: now + book.limits.requestTimeout).count
        #expect(book.pendingCount == 0)
        #expect(book.isEmpty)
    }

    @Test func aConnectionThatSaysNothingIsCutAtTheTimeout() {
        var book = RemoteConnectionBook()
        _ = book.opened(1, from: "a", at: 10)
        _ = book.opened(2, from: "b", at: 13)
        #expect(book.expired(at: 14.9).isEmpty)
        #expect(book.expired(at: 15) == [1])
        #expect(book.expired(at: 17.9) == [])
        #expect(book.expired(at: 18) == [2])
        #expect(book.isEmpty)
    }

    @Test func aSlotIsFreeAgainOnceItsConnectionCloses() {
        var book = RemoteConnectionBook()
        for id in 0..<book.limits.maxPending { _ = book.opened(id, from: "s\(id)", at: 0) }
        #expect(book.opened(99, from: "other", at: 0) == .refused)
        book.closed(3)
        #expect(book.opened(99, from: "other", at: 0) == .accepted)
    }

    @Test func fourReadersAtMostAndTheFifthIsRefused() {
        var book = RemoteConnectionBook()
        for id in 0..<4 {
            #expect(book.opened(id, from: "phone\(id)", at: 0) == .accepted)
            #expect(book.startStreaming(id) == .accepted)
        }
        #expect(book.streamingCount == 4)
        #expect(book.opened(4, from: "phone4", at: 0) == .accepted)
        #expect(book.startStreaming(4) == .refused)
        // The refused connection is still pending, so it times out like any other.
        #expect(book.pendingCount == 1)
        #expect(book.expired(at: 100) == [4])
        #expect(book.streamingCount == 4)
    }

    @Test func aReaderThatLeavesMakesRoomForAnother() {
        var book = RemoteConnectionBook()
        for id in 0..<4 {
            _ = book.opened(id, from: "p\(id)", at: 0)
            _ = book.startStreaming(id)
        }
        book.closed(2)
        #expect(book.streamingCount == 3)
        _ = book.opened(10, from: "p10", at: 0)
        #expect(book.startStreaming(10) == .accepted)
        #expect(book.streamingIDs == [0, 1, 3, 10])
    }

    @Test func readersAreNotCutByTheRequestTimeout() {
        var book = RemoteConnectionBook()
        _ = book.opened(1, from: "phone", at: 0)
        _ = book.startStreaming(1)
        #expect(book.expired(at: 3_600).isEmpty)
        #expect(book.streamingCount == 1)
    }

    @Test func aConnectionNobodyOpenedCannotStream() {
        var book = RemoteConnectionBook()
        #expect(book.startStreaming(5) == .refused)
        #expect(book.streamingCount == 0)
    }
}
