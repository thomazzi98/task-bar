import Foundation

/// The timer the interface shows while a meeting records: the time actually recorded, so a
/// pause does not count. It is derived from dates, never ticked into state, so a view that shows it
/// only needs a once-a-second timeline and the model does no work between ticks.
public struct RecordingTimer: Sendable, Equatable {
    public let startedAt: Date
    private var pausedTotal: TimeInterval = 0
    private var pausedSince: Date?

    public init(startedAt: Date) {
        self.startedAt = startedAt
    }

    public var isPaused: Bool { pausedSince != nil }

    public mutating func pause(at date: Date) {
        guard pausedSince == nil else { return }
        pausedSince = date
    }

    public mutating func resume(at date: Date) {
        guard let since = pausedSince else { return }
        pausedTotal += max(date.timeIntervalSince(since), 0)
        pausedSince = nil
    }

    /// Seconds recorded at `date`. Frozen while paused.
    public func elapsed(at date: Date) -> TimeInterval {
        let end = pausedSince ?? date
        return max(end.timeIntervalSince(startedAt) - pausedTotal, 0)
    }

    /// `12:47`, or `1:02:03` from one hour on.
    public func text(at date: Date) -> String {
        TranscriptMarkdown.timecode(elapsed(at: date))
    }
}
