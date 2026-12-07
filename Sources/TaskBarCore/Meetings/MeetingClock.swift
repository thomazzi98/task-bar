import Foundation

/// Converts host clock ticks (`mach_absolute_time`) to seconds since the meeting started.
///
/// Audio buffers are stamped with host time, so it is the one clock both sources can be compared
/// on. It keeps counting while the recording is paused, but it stops while the Mac sleeps: the
/// hours spent asleep are not part of meeting time. Everything stamped with meeting time (the
/// transcript, answer cards, screenshots) has to be read from this clock and not from a wall-clock
/// date, which would run ahead of the transcript after the first sleep. The timebase is injected so
/// tests need no mach calls.
public struct MeetingClock: Sendable {
    public let startTicks: UInt64
    private let numerator: UInt32
    private let denominator: UInt32

    public init(startTicks: UInt64, numerator: UInt32, denominator: UInt32) {
        self.startTicks = startTicks
        self.numerator = numerator
        // A zero denominator would divide by zero; treat a broken timebase as 1:1.
        self.denominator = max(denominator, 1)
    }

    /// A clock that starts now, using this machine's real timebase.
    public static func startingNow() -> MeetingClock {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return MeetingClock(startTicks: mach_absolute_time(), numerator: timebase.numer, denominator: timebase.denom)
    }

    /// Seconds between the start and `ticks`; 0 for ticks that fall before the start, because a
    /// buffer captured a moment before recording began belongs to second zero, not to the past.
    public func seconds(atTicks ticks: UInt64) -> TimeInterval {
        guard ticks > startTicks else { return 0 }
        let nanoseconds = Double(ticks - startTicks) * Double(numerator) / Double(denominator)
        return nanoseconds / 1_000_000_000
    }
}

/// Decides how one source's next buffer joins what has already been fed to its recogniser.
///
/// A timestamp jump inside one recogniser session corrupts what it recognises afterwards, so
/// audio is fed contiguously. A short hole (a dropped buffer) is filled with silence. A long one
/// ends the session and starts a new *epoch*, whose results are relative to its own start:
/// `epochStart + audioTime` is meeting time.
public struct SourceTimeline: Sendable {
    public enum Placement: Sendable, Equatable {
        /// Feed the buffer as it is.
        case contiguous
        /// Feed this many zero frames first, then the buffer.
        case padSilence(frames: Int)
        /// The hole is too long to pad. Finish the current session and start a new one with this
        /// buffer; the timeline has already moved to the new epoch.
        case restart
    }

    public let sampleRate: Double
    /// A buffer starting this close to where the last one ended is treated as contiguous. Real
    /// capture clocks wobble by a few milliseconds, and padding for that would only add noise.
    public let tolerance: TimeInterval
    /// The longest hole filled with silence.
    public let maximumPadding: TimeInterval

    /// Meeting time of frame 0 of the current recogniser session.
    public private(set) var epochStart: TimeInterval = 0
    /// Frames handed to the current session so far, padding included.
    public private(set) var framesFed = 0

    public init(sampleRate: Double, tolerance: TimeInterval = 0.2, maximumPadding: TimeInterval = 10) {
        self.sampleRate = sampleRate
        self.tolerance = tolerance
        self.maximumPadding = maximumPadding
    }

    /// Starts a new session whose first frame is at `meetingTime`.
    public mutating func beginEpoch(at meetingTime: TimeInterval) {
        epochStart = meetingTime
        framesFed = 0
    }

    /// Meeting time at which the next fed frame lands if nothing is inserted.
    public var nextFrameTime: TimeInterval {
        epochStart + Double(framesFed) / sampleRate
    }

    /// `captureTime` is the meeting time of the buffer's first frame. Call once per buffer: it
    /// advances `framesFed` by the padding (if any) plus `frames`.
    ///
    /// Never moves backwards: a buffer that claims to start before what was already fed is
    /// treated as contiguous. After `.restart` the timeline is in the new epoch and counts this
    /// buffer as fed, so a caller that still needs the old session's `epochStart` to place its
    /// remaining results must read it before calling.
    public mutating func place(captureTime: TimeInterval, frames: Int) -> Placement {
        let gap = captureTime - nextFrameTime

        if gap <= tolerance {
            framesFed += frames
            return .contiguous
        }
        if gap > maximumPadding {
            beginEpoch(at: captureTime)
            framesFed = frames
            return .restart
        }
        let padding = Int((gap * sampleRate).rounded())
        framesFed += padding + frames
        return .padSilence(frames: padding)
    }

    public func meetingTime(forAudioTime audioTime: TimeInterval) -> TimeInterval {
        epochStart + audioTime
    }
}
