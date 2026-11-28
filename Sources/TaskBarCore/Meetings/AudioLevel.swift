import Foundation

/// Level maths for the recording meters. Pure functions, so they run on the audio thread and in
/// tests alike.
public enum AudioLevel {
    /// Level below which `decibels(fromLinear:)` stops: digital silence has no finite value.
    public static let floorDecibels: Float = -120

    /// Largest absolute sample, 0...1 (clamped at 1) for normalised audio. A peak, not an average,
    /// because a meter that smooths too early hides clipping and short words.
    public static func peak(_ samples: UnsafeBufferPointer<Float>) -> Float {
        var peak: Float = 0
        for sample in samples {
            let magnitude = abs(sample)
            // `>` is false for NaN, so a corrupt sample cannot poison the meter.
            if magnitude > peak { peak = magnitude }
        }
        return min(peak, 1)
    }

    /// The same for 16-bit samples, scaled to 0...1.
    public static func peak(_ samples: UnsafeBufferPointer<Int16>) -> Float {
        var peak: Int32 = 0
        for sample in samples {
            // Widened first: `abs(Int16.min)` would overflow.
            let magnitude = abs(Int32(sample))
            if magnitude > peak { peak = magnitude }
        }
        return min(Float(peak) / 32768, 1)
    }

    /// 20·log10 of a linear amplitude, never below `floorDecibels`.
    public static func decibels(fromLinear value: Float) -> Float {
        guard value > 0 else { return floorDecibels }
        return max(20 * log10(value), floorDecibels)
    }

    /// Whether a peak is sound and not a dead source: above the threshold the meters use for that.
    /// The one rule behind the silence detector, "heard the other side", the sound check and the
    /// developer reports.
    public static func isAudible(peak: Float) -> Bool {
        decibels(fromLinear: peak) > LevelMeter.silenceThresholdDecibels
    }
}

/// Turns a stream of buffer peaks into something a meter can draw: a smoothed level with a fast
/// attack and a slow decay, and a silence detector.
public struct LevelMeter: Sendable {
    /// Anything quieter than this counts as silence. Room noise on a built-in microphone sits
    /// around -60 dBFS, so -70 only trips when the source is genuinely dead.
    public static let silenceThresholdDecibels: Float = -70
    /// The decibel value drawn as an empty meter. Speech peaks sit far above it.
    public static let displayFloorDecibels: Float = -60

    /// Seconds for the displayed level to close most of the way to a louder reading.
    public var attackTime: TimeInterval
    /// Seconds for it to fall back. Slower than the attack, so words do not flicker.
    public var decayTime: TimeInterval

    /// Smoothed level, 0...1.
    public private(set) var level: Float = 0

    private var lastFeedTime: TimeInterval?
    private var firstFeedTime: TimeInterval?
    private var lastLoudTime: TimeInterval?

    public init(attackTime: TimeInterval = 0.03, decayTime: TimeInterval = 0.35) {
        self.attackTime = attackTime
        self.decayTime = decayTime
    }

    /// Feeds one buffer's peak (0...1) captured at `time` (any increasing clock, in seconds).
    public mutating func feed(peak: Float, at time: TimeInterval) {
        let target = Self.displayLevel(forPeak: peak)
        if firstFeedTime == nil { firstFeedTime = time }
        if AudioLevel.isAudible(peak: peak) { lastLoudTime = time }

        if let lastFeedTime {
            let elapsed = max(time - lastFeedTime, 0)
            let constant = target > level ? attackTime : decayTime
            let share = constant > 0 ? 1 - Float(exp(-elapsed / constant)) : 1
            level += (target - level) * share
        } else {
            level = target
        }
        lastFeedTime = time
    }

    /// True when nothing louder than the silence threshold was fed for the last `window` seconds.
    /// False until a full window of buffers has been seen, so a source that has just started is
    /// not reported as dead.
    public func isSilent(at time: TimeInterval, window: TimeInterval = 5) -> Bool {
        guard let firstFeedTime else { return false }
        // Measured from the last loud buffer, or from the first buffer at all when there never was one.
        return time - (lastLoudTime ?? firstFeedTime) >= window
    }

    /// Maps a linear peak to 0...1 on a decibel scale, because loudness is perceived that way.
    static func displayLevel(forPeak peak: Float) -> Float {
        let decibels = AudioLevel.decibels(fromLinear: peak)
        let span = -displayFloorDecibels
        return min(max((decibels - displayFloorDecibels) / span, 0), 1)
    }
}
