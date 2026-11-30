import Foundation

/// Mixes the audio sources of a screen recording into one continuous stereo track.
///
/// Players that show one audio track play the first and ignore the rest, so the Mac's audio and
/// the microphone have to be one track. And a track with holes in it drifts out of step with the
/// picture in many players, so the track is continuous: it advances with the clock, silent when
/// nothing is playing and nobody is speaking.
///
/// Samples are interleaved `Float`, 48 kHz, two channels. Each source has a lane of its own, laid
/// out by the times its buffers were captured, and `drain` sums the lanes for a stretch of time and
/// hands it over. Nothing is read from a clock in here: the caller says what time it is, which is
/// what keeps this testable and what makes draining in steps the same as draining at once.
///
/// With a `MicrophoneLeveler` the microphone's lane is levelled as it is drained, listening to the
/// Mac's audio over the same stretch of time to tell the person from the speaker's echo of the call.
public struct AudioMixer: Sendable {
    public enum Source: Int, CaseIterable, Sendable {
        case system
        case microphone
    }

    /// What one source did to the timeline. Frames, not samples: one frame is a sample per channel.
    public struct SourceCounters: Equatable, Sendable {
        public var framesReceived = 0
        /// Frames captured before the track began. The first buffers of a source may predate the
        /// first picture, and the track starts at the picture.
        public var framesBeforeStart = 0
        /// Frames for a time that had already been written out, so they could not be placed.
        public var framesLate = 0
        /// Frames refused for being captured an implausible time ahead of the clock.
        public var framesRejected = 0
        /// Buffers that did not follow the previous one within the tolerance: a real gap, or the
        /// source's clock disagreeing with the host's.
        public var jumps = 0
        public var peak: Float = 0
        /// Frames captured while the recording was paused: the pause is cut out, so they have no place
        /// on the track and are not counted as lost.
        public var framesWhilePaused = 0

        /// Frames that could not be placed on the track.
        public var framesDropped: Int { framesLate + framesRejected }
        /// Frames that were placed on the track.
        public var framesPlaced: Int { max(framesReceived - framesBeforeStart - framesWhilePaused - framesDropped, 0) }

        public init() {}
    }

    public static let sampleRate = 48_000
    public static let channelCount = 2

    /// Capture time, in seconds on the capture clock, of the first frame of the track.
    public let startTime: TimeInterval
    /// A buffer that starts this close to where the previous one of its source ended is placed
    /// right after it. Capture timestamps wobble by a millisecond or two, and moving samples for
    /// that would only put clicks in the track. It is also the most a source can lead or trail
    /// the picture before it is put back on the clock: a hole shorter than this is closed up, and
    /// the next jump pays it back.
    public let tolerance: TimeInterval
    /// Frames this far ahead of the last written frame are refused: nothing legitimate is.
    public let maximumLead: TimeInterval

    /// Frames handed out so far: the track is this long.
    public private(set) var framesWritten = 0
    /// The loudest sample handed out, after limiting.
    public private(set) var mixedPeak: Float = 0
    /// Raises the microphone while the Mac is quiet. Nil leaves the microphone as it was captured.
    public private(set) var leveler: MicrophoneLeveler?
    /// The stretches the person paused. Their time is cut out of the track: a buffer is placed where
    /// it falls once the cuts before it are taken away, and one captured inside a pause is dropped.
    public private(set) var pauses: RecordingPauses

    /// What each source did to the timeline.
    public var counters: [Source: SourceCounters] {
        Dictionary(uniqueKeysWithValues: Source.allCases.map { ($0, sourceCounters[$0.rawValue]) })
    }

    /// Samples not yet handed out, from `framesWritten` on, and where each source's next buffer is
    /// expected to start (in frames from the start of the track). Indexed by `Source.rawValue`
    /// and changed in place: a lane held by a dictionary would be copied whole on every buffer.
    private var lanes: [Lane]
    private var sourceCounters: [SourceCounters]

    private struct Lane: Sendable {
        var samples: [Float] = []
        var expectedNextFrame: Int?
    }

    public init(
        startTime: TimeInterval, tolerance: TimeInterval = 0.03, maximumLead: TimeInterval = 30,
        leveler: MicrophoneLeveler? = nil, pauses: RecordingPauses = RecordingPauses()
    ) {
        self.startTime = startTime
        self.tolerance = tolerance
        self.maximumLead = maximumLead
        self.leveler = leveler
        self.pauses = pauses
        sourceCounters = Array(repeating: SourceCounters(), count: Source.allCases.count)
        lanes = Array(repeating: Lane(), count: Source.allCases.count)
    }

    /// Seconds of audio handed out so far.
    public var duration: TimeInterval { Double(framesWritten) / Double(Self.sampleRate) }

    /// Capture time of the end of what has been handed out.
    public var writtenUntil: TimeInterval { pauses.captureTime(ofRecorded: duration, since: startTime) }

    /// Starts a pause at capture time `time`. Nothing captured from then on is placed, and `drain`
    /// stops at this moment however far it is asked to go, until `resume`. Audio captured before it
    /// that arrives late is still placed, as the latency window is there to allow.
    public mutating func pause(at time: TimeInterval) {
        pauses.pause(at: time)
    }

    /// Ends the pause: what is captured from `time` on follows what was captured before the pause,
    /// with nothing between them.
    public mutating func resume(at time: TimeInterval) {
        pauses.resume(at: time)
    }

    /// Places `samples`, interleaved stereo, whose first frame was captured at `time`.
    ///
    /// A buffer that runs into a pause, out of it, or across a short one, is cut at the edges of the
    /// pause and only what is outside it is placed, so no sound is smeared over the cut and none from
    /// before it ends up after it.
    public mutating func add(_ samples: [Float], from source: Source, at time: TimeInterval) {
        let frames = samples.count / Self.channelCount
        guard frames > 0, time.isFinite else { return }
        let index = source.rawValue
        sourceCounters[index].framesReceived += frames
        sourceCounters[index].peak = max(sourceCounters[index].peak, Self.peak(of: samples))
        guard !pauses.isEmpty else {
            place(samples[...], frames: frames, from: source, at: time)
            return
        }

        let rate = Double(Self.sampleRate)
        var from = 0
        while from < frames {
            let remaining = frames - from
            let moment = time + Double(from) / rate
            if let cut = pauses.cuts.first(where: { moment >= $0.start && moment < ($0.end ?? .infinity) }) {
                // Inside a pause: skipped up to its end, or to the end of the buffer while it goes on.
                let skip = cut.end.map { Self.frames(from: moment, to: $0, limit: remaining) } ?? remaining
                sourceCounters[index].framesWhilePaused += skip
                from += skip
                continue
            }
            // Outside: placed up to the next pause, or to the end of the buffer.
            let count = pauses.cuts.first { $0.start > moment }.map { Self.frames(from: moment, to: $0.start, limit: remaining) } ?? remaining
            place(samples[from * Self.channelCount..<(from + count) * Self.channelCount], frames: count, from: source, at: moment)
            from += count
        }
    }

    /// Whole frames from `start` to `end` in seconds, at least one and at most `limit`. A frame that
    /// starts a hair before `end` is not counted: the sliver is for a boundary that is exactly a whole
    /// number of frames and came out a hair over it in floating point.
    private static func frames(from start: TimeInterval, to end: TimeInterval, limit: Int) -> Int {
        let frames = ((end - start) * Double(sampleRate) - 1e-6).rounded(.up)
        return max(Int(min(max(frames, 1), Double(limit))), 1)
    }

    /// Places a stretch of one source that lies outside every pause.
    private mutating func place(_ samples: ArraySlice<Float>, frames: Int, from source: Source, at time: TimeInterval) {
        let index = source.rawValue
        var position = Self.frameIndex(forOffset: pauses.recordedSeconds(at: time, since: startTime))
        if let expected = lanes[index].expectedNextFrame {
            if abs(position - expected) <= toleranceFrames {
                position = expected
            } else {
                sourceCounters[index].jumps += 1
            }
        }
        lanes[index].expectedNextFrame = position + frames

        guard position - framesWritten <= Int(maximumLead * Double(Self.sampleRate)) else {
            sourceCounters[index].framesRejected += frames
            return
        }

        // What falls before the start of the track, and what falls in time already handed out.
        let skipped = min(max(framesWritten - position, 0), frames)
        let beforeStart = min(max(-position, 0), skipped)
        sourceCounters[index].framesBeforeStart += beforeStart
        sourceCounters[index].framesLate += skipped - beforeStart

        guard skipped < frames else { return }
        let first = position + skipped - framesWritten
        let needed = (first + frames - skipped) * Self.channelCount
        if lanes[index].samples.count < needed {
            lanes[index].samples.append(contentsOf: repeatElement(0, count: needed - lanes[index].samples.count))
        }
        // A source that revisits a time it already placed replaces it instead of adding to it:
        // the same audio twice would be louder, not more.
        let from = samples.startIndex + skipped * Self.channelCount
        lanes[index].samples.replaceSubrange(
            first * Self.channelCount..<needed, with: samples[from..<(samples.startIndex + frames * Self.channelCount)]
        )
    }

    /// The mix of everything up to capture time `time`, interleaved, which is empty when the track
    /// has already been written that far. Stretches no source covers are zeros.
    public mutating func drain(upTo time: TimeInterval) -> [Float] {
        guard time.isFinite else { return [] }
        // The sliver is for a time that is a whole number of frames and came out a hair under it. A
        // time inside a pause is where the pause began: nothing is written for a recording that is paused.
        let ahead = (pauses.recordedSeconds(at: time, since: startTime) * Double(Self.sampleRate) + 1e-6).rounded(.down)
        // Not a clock reading: handing out that much would be an allocation that cannot be met.
        guard abs(ahead) <= Double(Self.frameLimit) else { return [] }
        let target = Int(ahead)
        let frames = target - framesWritten
        guard frames > 0 else { return [] }

        // Every lane's stretch, zeros where a source was not heard, so that the leveler's clock is
        // the track's and not whatever happened to arrive.
        let count = frames * Self.channelCount
        var windows = lanes.indices.map { takeWindow(of: $0, count: count) }
        let microphone = Source.microphone.rawValue
        if let leveled = leveler?.process(windows[microphone], system: windows[Source.system.rawValue]) {
            windows[microphone] = leveled
        }
        var mixed = [Float](repeating: 0, count: count)
        for window in windows {
            for position in 0..<count { mixed[position] += window[position] }
        }
        for index in mixed.indices {
            mixed[index] = Self.limit(mixed[index])
            mixedPeak = max(mixedPeak, abs(mixed[index]))
        }
        framesWritten = target
        return mixed
    }

    /// Where the limiter starts to bend the signal.
    private static let knee: Float = 0.9

    /// The loudest the mixed track gets. A little under full scale: decoding AAC overshoots what was
    /// encoded by a few percent, and a track that reaches 1.0 comes back clipped.
    public static let ceiling: Float = 0.97

    /// Keeps a sum inside [-`ceiling`, `ceiling`] without wrapping or hard clipping: untouched up to
    /// the knee, and bent smoothly towards the ceiling above it, so two loud sources together do not
    /// buzz.
    public static func limit(_ value: Float) -> Float {
        // NaN compares false everywhere, so a corrupt sample falls through to silence.
        guard value.isFinite else { return 0 }
        let magnitude = abs(value)
        guard magnitude > knee else { return value }
        let headroom = ceiling - knee
        let limited = knee + headroom * tanh((magnitude - knee) / headroom)
        return value < 0 ? -limited : limited
    }

    /// The next `count` samples of a lane, taken out of it: zeros where it has none.
    private mutating func takeWindow(of index: Int, count: Int) -> [Float] {
        let available = min(lanes[index].samples.count, count)
        var window = [Float](repeating: 0, count: count)
        guard available > 0 else { return window }
        window.replaceSubrange(0..<available, with: lanes[index].samples[0..<available])
        lanes[index].samples.removeFirst(available)
        return window
    }

    private var toleranceFrames: Int { Int((tolerance * Double(Self.sampleRate)).rounded()) }

    /// About 265 days of audio. Far past anything a recording reaches, and small enough that the
    /// arithmetic on frame numbers cannot overflow.
    private static let frameLimit = 1 << 40

    /// The frame `offset` seconds from the start of the track, held inside `frameLimit` so a
    /// timestamp that is finite but absurd lands far outside the track (and is refused as too far
    /// ahead, or counted as before the start) instead of trapping the conversion to `Int`.
    private static func frameIndex(forOffset offset: TimeInterval) -> Int {
        let frame = (offset * Double(sampleRate)).rounded()
        guard !frame.isNaN else { return 0 }
        return Int(min(max(frame, -Double(frameLimit)), Double(frameLimit)))
    }

    private static func peak(of samples: [Float]) -> Float {
        var peak: Float = 0
        for sample in samples where abs(sample) > peak { peak = abs(sample) }
        return min(peak, 1)
    }
}
