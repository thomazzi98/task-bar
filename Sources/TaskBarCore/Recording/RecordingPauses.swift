import Foundation

/// The stretches of a recording the person paused, and what taking them out of the timeline means.
///
/// A paused recording keeps its capture running and throws away what arrives, so the file holds no
/// frozen stretch and no gap: the time spent paused is cut out, and everything after a cut is moved
/// back by the length of the cuts before it. The pictures, the two audio sources and the mixer all
/// need the same answer to "where in the file does this moment go", which is why it lives in one
/// place that reads no clock: callers say what time it is, on the host clock the capture uses.
public struct RecordingPauses: Equatable, Sendable {
    /// One pause. `end` is nil while it is still going on.
    public struct Cut: Equatable, Sendable {
        public var start: TimeInterval
        public var end: TimeInterval?

        public init(start: TimeInterval, end: TimeInterval? = nil) {
            self.start = start
            self.end = end
        }

        /// How much of this pause is before `time`.
        func length(before time: TimeInterval) -> TimeInterval {
            max(min(end ?? time, time) - start, 0)
        }
    }

    public private(set) var cuts: [Cut] = []

    public init() {}

    public var isPaused: Bool { cuts.last?.end == nil && !cuts.isEmpty }

    public var isEmpty: Bool { cuts.isEmpty }

    /// How many times the recording was paused.
    public var count: Int { cuts.count }

    /// When the pause that is going on began.
    public var pausedSince: TimeInterval? { isPaused ? cuts.last?.start : nil }

    /// Starts a pause at `time`. False, and nothing changes, when one is already going on. A time
    /// before the end of the last pause is moved up to it: the cuts never overlap.
    @discardableResult
    public mutating func pause(at time: TimeInterval) -> Bool {
        guard !isPaused, time.isFinite else { return false }
        cuts.append(Cut(start: max(time, cuts.last?.end ?? time)))
        return true
    }

    /// Ends the pause that is going on at `time`. False when none is.
    @discardableResult
    public mutating func resume(at time: TimeInterval) -> Bool {
        guard isPaused, time.isFinite, var last = cuts.popLast() else { return false }
        last.end = max(time, last.start)
        cuts.append(last)
        return true
    }

    /// Everything paused up to `time`, a pause still going on counted until then.
    public func pausedSeconds(until time: TimeInterval) -> TimeInterval {
        cuts.reduce(0) { $0 + $1.length(before: time) }
    }

    /// Whether `time` falls inside a pause, which is a moment that is not in the recording.
    public func contains(_ time: TimeInterval) -> Bool {
        cuts.contains { time >= $0.start && time < ($0.end ?? .infinity) }
    }

    /// How far into the recording `time` is, counted from `origin` with every pause taken out: where
    /// in the file the moment goes, as seconds from where the file begins. A time inside a pause is
    /// where that pause begins, which is what makes a mixer that is asked for "everything up to now"
    /// stop at the cut while the recording is paused. Pauses before `origin` do not count: the file
    /// begins at the first picture.
    public func recordedSeconds(at time: TimeInterval, since origin: TimeInterval) -> TimeInterval {
        let moment = effectiveMoment(time, since: origin)
        return moment - origin - removedSeconds(before: moment, since: origin)
    }

    /// How much of the time between `origin` and `time` was paused, which is how far a picture
    /// captured at `time` is moved back in the file. Zero until the first pause begins.
    public func removedSeconds(before time: TimeInterval, since origin: TimeInterval) -> TimeInterval {
        let moment = effectiveMoment(time, since: origin)
        return cuts.reduce(0.0) { total, cut in
            total + max(min(cut.end ?? moment, moment) - max(cut.start, origin), 0)
        }
    }

    /// A time inside a pause stands still at the start of the pause.
    private func effectiveMoment(_ time: TimeInterval, since origin: TimeInterval) -> TimeInterval {
        guard let inside = cuts.first(where: { time >= $0.start && time < ($0.end ?? .infinity) }) else { return time }
        return max(inside.start, origin)
    }

    /// The inverse: the moment on the capture clock that is `seconds` into the recording. A moment
    /// that is right where a pause begins is the start of it, and none is past a pause still going on.
    public func captureTime(ofRecorded seconds: TimeInterval, since origin: TimeInterval) -> TimeInterval {
        var time = origin + seconds
        for cut in cuts {
            let start = max(cut.start, origin)
            guard time > start else { break }
            guard let end = cut.end else { return start }
            time += max(end - start, 0)
        }
        return time
    }

    /// The same moment as a time on the capture clock: `origin` plus how far into the recording it
    /// is. This is what a picture's timestamp becomes in the file.
    public func fileTime(at time: TimeInterval, since origin: TimeInterval) -> TimeInterval {
        origin + recordedSeconds(at: time, since: origin)
    }
}
