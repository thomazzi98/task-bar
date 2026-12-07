import Foundation

/// The stretches of a recording during which the screen was off or the Mac was locked.
///
/// With the display asleep or the session locked ScreenCaptureKit sends no pictures, while sound may
/// go on, so the file holds a still picture for that stretch and the person is not told why. A screen
/// that simply does not change also sends few pictures, so a gap in the pictures proves nothing; what
/// does is the system saying so: the display going to sleep and waking (`NSWorkspace`) and the
/// session being locked and unlocked (the distributed `com.apple.screenIsLocked` and
/// `screenIsUnlocked`). The recorder tells this value what it hears, with the time on the capture
/// clock, and asks it at the end how long the screen was dark.
///
/// The recording is neither stopped nor paused for this. A pause is time that is not in the file, so
/// the part of a dark stretch that fell inside one does not count.
public struct ScreenDarkness: Equatable, Sendable {
    /// What the system said.
    public enum Event: Equatable, Sendable {
        case displaysSlept
        case displaysWoke
        case locked
        case unlocked
    }

    /// Less than this is not worth a sentence: a display that dims and wakes at a touch is not a
    /// stretch anyone would look for in the file.
    public static let noticeThreshold: TimeInterval = 10

    private struct Stretch: Equatable, Sendable {
        var start: TimeInterval
        var end: TimeInterval?
    }

    private var displaysAreAsleep = false
    private var isLocked = false
    private var stretches: [Stretch] = []

    public init() {}

    /// The screen is off or the Mac is locked right now.
    public var isDark: Bool { displaysAreAsleep || isLocked }

    /// Takes in one thing the system said, at `time` on the capture clock. Saying the same thing twice,
    /// or waking what was never asleep, changes nothing.
    public mutating func note(_ event: Event, at time: TimeInterval) {
        guard time.isFinite else { return }
        let wasDark = isDark
        switch event {
        case .displaysSlept: displaysAreAsleep = true
        case .displaysWoke: displaysAreAsleep = false
        case .locked: isLocked = true
        case .unlocked: isLocked = false
        }
        if isDark, !wasDark {
            stretches.append(Stretch(start: max(time, stretches.last?.end ?? time)))
        } else if !isDark, wasDark, var last = stretches.popLast() {
            last.end = max(time, last.start)
            stretches.append(last)
        }
    }

    /// How long the screen was dark between `origin` and `end`, the part of it inside a pause left
    /// out: what the file shows as a still picture. A stretch that is still going on counts until `end`.
    public func darkSeconds(since origin: TimeInterval, until end: TimeInterval, excluding pauses: RecordingPauses = RecordingPauses()) -> TimeInterval {
        guard end > origin else { return 0 }
        return stretches.reduce(0) { total, stretch in
            let start = max(stretch.start, origin)
            let stop = min(stretch.end ?? end, end)
            guard stop > start else { return total }
            let paused = pauses.cuts.reduce(0.0) { sum, cut in
                sum + max(min(cut.end ?? stop, stop) - max(cut.start, start), 0)
            }
            return total + max(stop - start - paused, 0)
        }
    }

    /// What a person is told about `seconds` of dark screen, or nil when it was too little to say.
    ///
    /// Only what is known: how long the screen was dark and that macOS sends no new pictures then.
    /// What the file holds for that stretch was not looked at (a still picture, a black one, a jump),
    /// and neither was how much sound macOS went on delivering, so the sentence says "may".
    public static func sentence(forDarkSeconds seconds: TimeInterval) -> String? {
        guard seconds.isFinite, seconds >= noticeThreshold else { return nil }
        return "The screen was off or locked for \(words(seconds)) of this recording. macOS sends no new pictures then, so that part may show a still picture, and some sound may be missing."
    }

    /// "40 s", "2 min", "2 min 10 s": to the second, which is what a person reads off a timeline.
    static func words(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded()), 0)
        guard total >= 60 else { return "\(total) s" }
        let minutes = total / 60
        let rest = total % 60
        return rest == 0 ? "\(minutes) min" : "\(minutes) min \(rest) s"
    }
}
