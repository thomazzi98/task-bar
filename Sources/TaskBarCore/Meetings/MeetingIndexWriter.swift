import Foundation

/// Writes the index of a meetings folder (`MeetingStore.writeIndex`) away from the caller's thread,
/// one write at a time.
///
/// The index reads every `meeting.json` there is, which at three hundred meetings took 155 ms on
/// the main thread, twice for every meeting recorded. It runs here, at utility priority, and the
/// caller awaits it or not as it likes.
///
/// Requests that arrive while a write is running are folded into one more write that starts when it
/// ends, so two writers never interleave on the same files and a burst costs two writes however
/// long it is. A caller is told about a write that began after it asked, so what it changed just
/// before is in the file it hears about.
public actor MeetingIndexWriter {
    private let write: @Sendable (MeetingStore) throws -> Void
    private var wanted: MeetingStore?
    private var running: Task<Bool, Never>?

    /// - Parameter write: What one write does. Only a test has a reason to change it.
    public init(write: @escaping @Sendable (MeetingStore) throws -> Void = { try $0.writeIndex() }) {
        self.write = write
    }

    /// One writer per meetings folder, whichever copy of the store asks: the store itself is a
    /// value that is made again whenever it is needed.
    public static func writer(for store: MeetingStore) -> MeetingIndexWriter {
        registry.writer(forRoot: store.root.standardizedFileURL.path)
    }

    private static let registry = Registry()

    /// Writes the index, or has it written by the write that is already due. Returns whether the
    /// write it waited for succeeded.
    public func refresh(_ store: MeetingStore) async -> Bool {
        wanted = store
        let task: Task<Bool, Never>
        if let running {
            task = running
        } else {
            // Inherits the actor, which is what serialises the writes; the priority is the point.
            task = Task(priority: .utility) { self.drain() }
            running = task
        }
        return await task.value
    }

    private func drain() -> Bool {
        var succeeded = true
        while let store = wanted {
            wanted = nil
            succeeded = (try? write(store)) != nil
        }
        running = nil
        return succeeded
    }

    private final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var writers: [String: MeetingIndexWriter] = [:]

        func writer(forRoot root: String) -> MeetingIndexWriter {
            lock.lock()
            defer { lock.unlock() }
            if let existing = writers[root] { return existing }
            let created = MeetingIndexWriter()
            writers[root] = created
            return created
        }
    }
}

extension MeetingStore {
    /// `writeIndex()` off the calling thread and serialised with every other write to this folder's
    /// index (see `MeetingIndexWriter`). Returns whether it was written.
    @discardableResult
    public func refreshIndex() async -> Bool {
        await MeetingIndexWriter.writer(for: self).refresh(self)
    }
}
