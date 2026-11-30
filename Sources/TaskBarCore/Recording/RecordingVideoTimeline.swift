import Foundation

/// One pause of a screen recording, on the video's own capture timeline: seconds since its first
/// picture, with nothing taken out. The file holds none of it.
///
/// This is what a meeting's document keeps of a pause. A video with pauses cut out is no longer one
/// offset from the transcript's clock, so mapping a line of the transcript to a moment in the file
/// needs to know where the cuts were (`RecordingVideoTimeline`).
public struct RecordedPause: Codable, Equatable, Sendable {
    public var start: TimeInterval
    public var end: TimeInterval

    public init(start: TimeInterval, end: TimeInterval) {
        self.start = start
        self.end = end
    }

    public var length: TimeInterval { max(end - start, 0) }

    /// Lenient, like the rest of the meeting's document: a pause that cannot be read is an empty one,
    /// which `RecordingVideoTimeline` ignores.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        start = (try? container.decodeIfPresent(TimeInterval.self, forKey: .start)) ?? 0
        end = (try? container.decodeIfPresent(TimeInterval.self, forKey: .end)) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case start, end }
}

extension RecordingPauses {
    /// The pauses that are over, as spans since `origin` (the capture clock's reading at the first
    /// picture), what a meeting's document keeps, and what the count and the length said of pauses are
    /// made of. A pause still going on when the recording ended is left out on purpose: the file ends
    /// where it began, so there is no cut, and everything after it is already past the end of the
    /// video (and "resumed" would be a lie on the transcript). A pause that was over before the first
    /// picture is not in the file at all and is left out too; one that began before it is cut to begin
    /// there.
    public func recordedPauses(since origin: TimeInterval) -> [RecordedPause] {
        cuts.compactMap { cut in
            guard let end = cut.end, origin.isFinite else { return nil }
            let span = RecordedPause(start: max(cut.start - origin, 0), end: end - origin)
            return span.length > 0 ? span : nil
        }
    }
}

extension ScreenRecordingResult {
    /// The pauses of this recording as a meeting's document keeps them. Empty when it was never
    /// paused, and when no picture was recorded, so nothing is known of where the file begins.
    public var recordedPauses: [RecordedPause] {
        guard let origin = statistics.originHostSeconds else { return [] }
        return statistics.pauses.recordedPauses(since: origin)
    }
}

/// Where a screen recording sits on its meeting's transcript, and so where in the video a moment of
/// the meeting is.
///
/// The transcript's clock and the video's differ by the recording's offset (the meeting's time at
/// the first picture), and then by every pause: each one is cut out of the file, so everything after
/// it is that much earlier in the video. Pure, so every edge can be tested: a line before the video
/// began, one inside a pause, one after it ended.
public struct RecordingVideoTimeline: Equatable, Sendable {
    /// The meeting's time at the video's first picture.
    public var offsetSeconds: TimeInterval
    /// How long the video is, with the pauses taken out.
    public var duration: TimeInterval
    /// The pauses, in order and not overlapping.
    public var pauses: [RecordedPause]

    /// Nil when the video cannot be placed: the document does not know where it begins (a recording
    /// that was finished after a crash, or made before this was kept) or how long it is.
    public init?(offsetSeconds: TimeInterval?, duration: TimeInterval?, pauses: [RecordedPause] = []) {
        guard let offsetSeconds, offsetSeconds.isFinite, offsetSeconds >= 0,
              let duration, duration.isFinite, duration > 0
        else { return nil }
        self.offsetSeconds = offsetSeconds
        self.duration = duration
        // Sorted, and each cut to begin where the one before it ended, so a hand-edited or damaged
        // document cannot make the same second count twice.
        var ordered: [RecordedPause] = []
        var floor = 0.0
        for pause in pauses.filter({ $0.start.isFinite && $0.end.isFinite && $0.length > 0 }).sorted(by: { $0.start < $1.start }) {
            let span = RecordedPause(start: max(pause.start, floor), end: pause.end)
            guard span.length > 0 else { continue }
            ordered.append(span)
            floor = span.end
        }
        self.pauses = ordered
    }

    /// The total time paused, which is on the transcript and not in the file.
    public var pausedSeconds: TimeInterval { pauses.reduce(0) { $0 + $1.length } }

    /// The meeting's time when the video ends.
    public var endMeetingSeconds: TimeInterval { offsetSeconds + duration + pausedSeconds }

    /// Where in the video `meetingTime` is, in seconds from its start, or nil when the video does not
    /// hold that moment: it is before the first picture, inside a pause, or after the last.
    public func videoSeconds(atMeetingTime meetingTime: TimeInterval) -> TimeInterval? {
        guard meetingTime.isFinite else { return nil }
        let captured = meetingTime - offsetSeconds
        guard captured >= 0 else { return nil }
        var removed = 0.0
        for pause in pauses {
            if captured >= pause.end {
                removed += pause.length
            } else if captured >= pause.start {
                return nil
            }
        }
        let seconds = captured - removed
        return seconds < duration ? seconds : nil
    }
}

/// A moment in one of a meeting's screen recordings.
public struct TranscriptVideoMoment: Equatable, Sendable {
    /// Which recording, as the caller named it.
    public var recordingID: String
    public var seconds: TimeInterval

    public init(recordingID: String, seconds: TimeInterval) {
        self.recordingID = recordingID
        self.seconds = seconds
    }
}

public enum TranscriptVideo {
    /// The moment of the recording that holds `meetingTime`, or nil when none does. Recordings do not
    /// overlap (one runs at a time), but their offsets are measured and can disagree by a moment at a
    /// boundary: the one that began first wins.
    public static func moment(
        atMeetingTime meetingTime: TimeInterval,
        in recordings: [(id: String, timeline: RecordingVideoTimeline)]
    ) -> TranscriptVideoMoment? {
        for recording in recordings.sorted(by: { $0.timeline.offsetSeconds < $1.timeline.offsetSeconds }) {
            if let seconds = recording.timeline.videoSeconds(atMeetingTime: meetingTime) {
                return TranscriptVideoMoment(recordingID: recording.id, seconds: seconds)
            }
        }
        return nil
    }
}
