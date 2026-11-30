import Foundation

/// The last stretch of one source's audio, in memory only, so that a finished segment's audio can be
/// cut out by the times the recogniser gave it.
///
/// 16 kHz mono 16-bit, indexed by meeting time. Audio is only ever added at the end; what falls off
/// the front is gone for good, and a request for it is refused rather than answered with part of it.
/// Nothing here is written anywhere: it is the one copy of the audio TaskBar keeps, and it keeps it
/// for under a minute.
public struct AudioRing: Sendable {
    public let sampleRate: Int
    /// The most samples held. Older ones are dropped as new ones arrive.
    public let capacity: Int
    /// A buffer starting this close to where the last one ended is treated as contiguous, as
    /// `SourceTimeline` does: capture clocks wobble by a few milliseconds.
    public let tolerance: TimeInterval

    private var samples: [Int16]
    /// Index of the oldest sample in `samples`.
    private var head = 0
    private var count = 0
    /// Meeting time of the sample after the last one held.
    public private(set) var endTime: TimeInterval = 0

    public init(sampleRate: Int = 16_000, seconds: TimeInterval = 40, tolerance: TimeInterval = 0.2) {
        self.sampleRate = sampleRate
        capacity = max(Int(Double(sampleRate) * seconds), 1)
        self.tolerance = tolerance
        samples = [Int16](repeating: 0, count: capacity)
    }

    /// How many samples are held.
    public var sampleCount: Int { count }

    /// Meeting time of the oldest sample held.
    public var startTime: TimeInterval { endTime - Double(count) / Double(sampleRate) }

    /// Adds audio that was captured at meeting time `time`. A hole before it is filled with silence,
    /// so a sample's place in the ring is always its place in the meeting; a hole as long as the ring
    /// itself leaves nothing worth keeping, and starts the ring again.
    public mutating func append(_ chunk: [Int16], at time: TimeInterval) {
        guard !chunk.isEmpty else { return }
        if count == 0 {
            endTime = time
        } else {
            let gap = time - endTime
            if gap > tolerance {
                let missing = Int((gap * Double(sampleRate)).rounded())
                if missing >= capacity {
                    clear()
                    endTime = time
                } else {
                    push(count: missing) { _ in 0 }
                }
            }
        }
        // A chunk longer than the ring keeps its end.
        let usable = chunk.count > capacity ? Array(chunk.suffix(capacity)) : chunk
        if usable.count < chunk.count { endTime += Double(chunk.count - usable.count) / Double(sampleRate) }
        push(count: usable.count) { usable[$0] }
    }

    /// Adds silence of `seconds`, for audio that was muted: its time passes, its sound is not kept.
    public mutating func appendSilence(seconds: TimeInterval, at time: TimeInterval) {
        append([Int16](repeating: 0, count: max(Int((seconds * Double(sampleRate)).rounded()), 0)), at: time)
    }

    /// The samples from `start` to `end` (meeting time), or nil when any of that is no longer held
    /// or has not arrived. A request that reaches a few milliseconds past either end is trimmed to
    /// it, which is how far the recogniser's times can be trusted.
    public func slice(from start: TimeInterval, to end: TimeInterval, slack: TimeInterval = 0.05) -> [Int16]? {
        guard count > 0, end > start else { return nil }
        guard start >= startTime - slack, end <= endTime + slack else { return nil }
        let first = max(Int(((start - startTime) * Double(sampleRate)).rounded()), 0)
        let last = min(Int(((end - startTime) * Double(sampleRate)).rounded()), count)
        guard last > first else { return nil }
        return (first..<last).map { samples[(head + $0) % capacity] }
    }

    public mutating func clear() {
        head = 0
        count = 0
    }

    private mutating func push(count added: Int, _ value: (Int) -> Int16) {
        guard added > 0 else { return }
        // Only the newest `capacity` samples of a long push can stay.
        let skipped = max(added - capacity, 0)
        for index in skipped..<added {
            let slot = (head + count) % capacity
            samples[slot] = value(index)
            if count == capacity {
                head = (head + 1) % capacity
            } else {
                count += 1
            }
        }
        endTime += Double(added) / Double(sampleRate)
    }
}
