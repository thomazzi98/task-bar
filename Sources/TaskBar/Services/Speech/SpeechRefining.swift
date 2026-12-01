import Foundation
import TaskBarCore

/// One finished segment's audio, on its way to a second recogniser.
struct RefinementJob: Sendable {
    var speaker: MeetingSpeaker
    var sequence: Int
    var language: MeetingLanguage
    /// 16 kHz mono pieces of at most ten seconds, in order.
    var pieces: [[Int16]]
    var prompt: String?
    /// What the live recogniser wrote for the segment, so that a phrase it also heard is not mistaken
    /// for one the second recogniser made up.
    var live: String

    var id: String { "\(speaker.rawValue)-\(sequence)" }
}

enum RefinementOutcome: Sendable, Equatable {
    /// What the second recogniser wrote, whole segment, before the guards have looked at it.
    case text(String)
    /// The request waited too long behind others, or the line was full: Apple's text stays.
    case dropped
    /// The server could not be reached or said no. The reason is for the log, not the person.
    case failed(String)
    /// The meeting ended first.
    case cancelled
}

/// What a second recogniser has done so far, for the developer reports.
struct RefinementStatistics: Sendable, Equatable {
    var requests = 0
    var dropped = 0
    var failed = 0
    /// Pieces of an answer that were only a stock phrase over silence and were left out of the text.
    var silentPiecesLeftOut = 0
    /// Seconds spent waiting on the server, summed over requests.
    var serverSeconds: TimeInterval = 0
    var serverProcessIdentifier: Int32?

    var meanRequestSeconds: TimeInterval { requests == 0 ? 0 : serverSeconds / Double(requests) }
}

/// What became of one segment's second pass, for the developer reports.
struct RefinementRecord: Sendable, Equatable {
    enum Disposition: Sendable, Equatable {
        /// Whisper's text replaced Apple's.
        case replaced
        /// Whisper answered and the guards kept Apple's text, for this reason.
        case kept(RefinementGuard.Reason)
        /// Never sent: the segment's audio was not usable or it was an echo.
        case notSent(String)
        case dropped
        case failed(String)
        /// Still being worked on when the meeting stopped, after the wait for it.
        case timedOut

        var text: String {
            switch self {
            case .replaced: "replaced"
            case .kept(let reason): "kept Apple's (\(reason.rawValue))"
            case .notSent(let reason): "not sent (\(reason))"
            case .dropped: "dropped (the queue fell behind)"
            case .failed(let reason): "failed (\(reason))"
            case .timedOut: "not done by the time the meeting stopped"
            }
        }
    }

    var id: String
    var speaker: MeetingSpeaker
    /// What the live recogniser wrote.
    var live: String
    /// What Whisper answered, before the guards.
    var whisper: String?
    var disposition: Disposition
    var segmentStart: TimeInterval
    var segmentEnd: TimeInterval
    /// Meeting time at which the answer arrived.
    var arrivedAt: TimeInterval?

    /// How long after the end of the speech the answer came.
    var delay: TimeInterval? { arrivedAt.map { $0 - segmentEnd } }

    /// Whisper's letters and digits over the live recogniser's, which is what the guard on length
    /// compares.
    var lengthRatio: Double? {
        guard let whisper else { return nil }
        func count(_ text: String) -> Int { text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count }
        let liveCount = count(live)
        return liveCount > 0 ? Double(count(whisper)) / Double(liveCount) : nil
    }
}

/// Everything the second recogniser did in a meeting.
struct RefinementReport: Sendable {
    var records: [RefinementRecord]
    var statistics: RefinementStatistics
    /// Requests that had not come back yet.
    var pending: Int
}

/// What the recorder needs of a second recogniser: be told a meeting began and ended, and turn a
/// segment's audio into text. Everything else (the server, its queue) is the implementation's.
protocol SpeechRefining: Sendable {
    /// A meeting begins. Starts what has to run, without waiting for it to be ready. False when it
    /// cannot run at all, in which case the meeting goes on without it.
    func begin() async -> Bool
    func refine(_ job: RefinementJob) async -> RefinementOutcome
    /// The meeting is paused: nothing will be said, so nothing more will be sent. What was started for
    /// it may be stopped if the pause goes on.
    func pause() async
    /// The meeting records again: what was stopped during the pause starts again.
    func resume() async
    /// The meeting ended: what is queued is dropped and the server stops once it is idle.
    func end() async
    func statistics() async -> RefinementStatistics
}
