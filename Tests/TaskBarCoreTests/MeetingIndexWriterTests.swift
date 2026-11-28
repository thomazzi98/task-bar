import Foundation
import Testing
@testable import TaskBarCore

/// Records what the writer's passes did, from whichever thread they run on.
private final class PassRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var running = 0
    private(set) var passes: [Int] = []
    private(set) var mostAtOnce = 0

    func begin(requestedBy marker: Int) {
        lock.withLock {
            running += 1
            mostAtOnce = max(mostAtOnce, running)
            passes.append(marker)
        }
    }

    func end() {
        lock.withLock { running -= 1 }
    }
}

@Suite("Writing the meetings index")
struct MeetingIndexWriterTests {
    /// Which request a pass was for is carried by the store's time zone, which a test controls.
    private func store(_ marker: Int, root: URL = URL(fileURLWithPath: "/tmp/taskbar-index-tests")) -> MeetingStore {
        MeetingStore(root: root, timeZone: TimeZone(secondsFromGMT: marker) ?? .current)
    }

    @Test func aBurstOfRequestsBecomesTwoWritesThatNeverOverlap() async throws {
        let recorder = PassRecorder()
        let gate = DispatchSemaphore(value: 0)
        let writer = MeetingIndexWriter { requested in
            recorder.begin(requestedBy: requested.timeZone.secondsFromGMT())
            defer { recorder.end() }
            // The first write is held until the others are waiting behind it.
            if requested.timeZone.secondsFromGMT() == 1 { gate.wait() }
        }

        let first = Task { await writer.refresh(store(1)) }
        try await Task.sleep(for: .milliseconds(50))
        let others = (2...10).map { index in Task { await writer.refresh(store(index)) } }
        try await Task.sleep(for: .milliseconds(100))
        gate.signal()

        var results = [await first.value]
        for task in others { results.append(await task.value) }

        #expect(results.allSatisfy { $0 })
        #expect(recorder.passes.count == 2)
        #expect(recorder.mostAtOnce == 1)
        // The second write is for something asked after the first began, not for the first again.
        #expect((recorder.passes.last ?? 0) > 1)
    }

    @Test func aRequestMadeAfterAWriteHasEndedGetsAWriteOfItsOwn() async {
        let recorder = PassRecorder()
        let writer = MeetingIndexWriter { requested in
            recorder.begin(requestedBy: requested.timeZone.secondsFromGMT())
            recorder.end()
        }
        _ = await writer.refresh(store(1))
        _ = await writer.refresh(store(2))
        #expect(recorder.passes == [1, 2])
    }

    @Test func aFailedWriteIsReportedAndDoesNotStopTheNextOne() async {
        struct Failure: Error {}
        let writer = MeetingIndexWriter { requested in
            if requested.timeZone.secondsFromGMT() == 1 { throw Failure() }
        }
        #expect(await writer.refresh(store(1)) == false)
        #expect(await writer.refresh(store(2)) == true)
    }

    @Test func oneWriterServesEveryCopyOfTheStoreForAFolder() {
        let first = MeetingIndexWriter.writer(for: store(1, root: URL(fileURLWithPath: "/tmp/taskbar-index-a")))
        let again = MeetingIndexWriter.writer(for: store(2, root: URL(fileURLWithPath: "/tmp/taskbar-index-a/")))
        let other = MeetingIndexWriter.writer(for: store(1, root: URL(fileURLWithPath: "/tmp/taskbar-index-b")))
        #expect(first === again)
        #expect(first !== other)
    }

    @Test func theIndexIsWrittenAndListsTheMeetings() async throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let store = MeetingStore(root: directory.url.appendingPathComponent("Meetings", isDirectory: true))
        let meeting = Meeting(title: "Budget review", startedAt: referenceDate, state: .ended)
        let folder = try store.createMeeting(meeting)
        try store.save(meeting, in: folder)

        #expect(await store.refreshIndex())

        let index = try String(contentsOf: store.root.appendingPathComponent("INDEX.md"), encoding: .utf8)
        #expect(index.contains("Budget review"))
        #expect(FileManager.default.fileExists(atPath: store.root.appendingPathComponent("CLAUDE.md").path))
    }
}
