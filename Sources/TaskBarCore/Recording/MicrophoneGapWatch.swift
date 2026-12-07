import Foundation

/// Notices when the microphone stops sending sound during a recording.
///
/// A microphone that works delivers buffers all the time, silence included. One that stops (it was
/// unplugged, a Bluetooth headset dropped, the device was taken over by another app) leaves the
/// file with no voice from then on, and nothing else says so. The recorder tells this about each
/// buffer it receives and about each tick of its clock, and the gaps add up.
///
/// A recording that is paused is not waiting for the microphone, so a pause is not a gap: the clock
/// stops counting for its length.
public struct MicrophoneGapWatch: Sendable {
    /// Nothing for this long is a gap and not a late buffer.
    public static let tolerance: TimeInterval = 3
    /// Gaps adding up to this much are told to the person; less is not worth a sentence.
    public static let noticeThreshold: TimeInterval = 5

    private var lastArrival: TimeInterval
    private var lastTick: TimeInterval
    private var isInGap = false
    private var isPaused = false
    /// Seconds the microphone was silent for longer than `tolerance`, counted from the moment it
    /// last sent sound.
    public private(set) var gapSeconds: TimeInterval = 0

    /// `now` is when the watch starts: a microphone that never sends anything is a gap from then.
    public init(startingAt now: TimeInterval) {
        lastArrival = now
        lastTick = now
    }

    public mutating func microphoneArrived(at now: TimeInterval) {
        lastArrival = max(lastArrival, now)
    }

    /// The recording was paused at `now`: what the microphone does until `resume` is not counted. It is
    /// still told about, so a microphone that comes back during a pause is known to be back.
    public mutating func pause(at now: TimeInterval) {
        tick(at: now)
        isPaused = true
    }

    /// The recording went on at `now`. A microphone that went quiet during the pause is counted as
    /// quiet from here, not from the moment it was last heard; one that was already in a gap before
    /// the pause is still in it.
    public mutating func resume(at now: TimeInterval) {
        guard isPaused else { return }
        isPaused = false
        if !isInGap { lastArrival = max(lastArrival, now) }
        lastTick = now
    }

    /// Called on every tick of the recorder's clock.
    public mutating func tick(at now: TimeInterval) {
        guard !isPaused else { return }
        let silent = now - lastArrival
        if silent > Self.tolerance {
            // The first tick past the tolerance counts all of the silence so far; later ones what is new.
            gapSeconds += isInGap ? max(now - lastTick, 0) : silent
            isInGap = true
        } else {
            isInGap = false
        }
        lastTick = now
    }

    /// What a person is told about `seconds` of microphone gap, or nil when it was too little to say.
    public static func sentence(forGapSeconds seconds: TimeInterval) -> String? {
        guard seconds.isFinite, seconds >= noticeThreshold else { return nil }
        return "Your microphone stopped sending sound for about \(duration(seconds)) during the recording, so your voice is missing there."
    }

    /// "12 seconds", "1 minute", "4 minutes": rounded to what a person would say.
    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 60 {
            let rounded = max(Int((seconds / 5).rounded()) * 5, 5)
            return rounded >= 60 ? "1 minute" : "\(rounded) seconds"
        }
        let minutes = Int((seconds / 60).rounded())
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}
