import Foundation

/// The line of requests waiting for the one server, which takes them one at a time.
///
/// Whisper keeps up with a meeting by a wide margin (a request is about a second, a source finishes a
/// segment every few seconds), so a queue only builds when the Mac is busy with something else. When
/// it does, the oldest requests are given up: their text would arrive long after the person has
/// moved on, and Apple's text stays. Dictation goes first and is never given up here, because a
/// person is waiting for it and the caller has a limit of its own.
public struct RefinementQueue<Item: Sendable>: Sendable {
    public enum Priority: Sendable {
        case meeting
        case dictation
    }

    public struct Entry: Sendable {
        public var item: Item
        public var priority: Priority
        public var queuedAt: TimeInterval
    }

    /// The longest a meeting request may wait before it is no longer worth sending.
    public let maximumAge: TimeInterval
    /// The most meeting requests waiting at once.
    public let capacity: Int

    private var entries: [Entry] = []

    public init(maximumAge: TimeInterval = 10, capacity: Int = 12) {
        self.maximumAge = maximumAge
        self.capacity = max(capacity, 1)
    }

    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }

    /// Adds a request and returns the ones that had to go to make room.
    @discardableResult
    public mutating func push(_ item: Item, priority: Priority = .meeting, at time: TimeInterval) -> [Item] {
        entries.append(Entry(item: item, priority: priority, queuedAt: time))
        var dropped: [Item] = []
        while entries.filter({ $0.priority == .meeting }).count > capacity,
              let oldest = entries.firstIndex(where: { $0.priority == .meeting }) {
            dropped.append(entries.remove(at: oldest).item)
        }
        return dropped
    }

    /// The next request to send, and the ones given up on the way because they waited too long.
    /// Dictation first, then the oldest meeting request that is still worth sending.
    public mutating func pop(at time: TimeInterval) -> (next: Item?, dropped: [Item]) {
        var dropped: [Item] = []
        entries.removeAll { entry in
            guard entry.priority == .meeting, time - entry.queuedAt > maximumAge else { return false }
            dropped.append(entry.item)
            return true
        }
        guard let index = entries.firstIndex(where: { $0.priority == .dictation }) ?? entries.indices.first else {
            return (nil, dropped)
        }
        return (entries.remove(at: index).item, dropped)
    }

    /// Empties the queue, for the end of a meeting.
    public mutating func removeAll() -> [Item] {
        defer { entries = [] }
        return entries.map(\.item)
    }
}
