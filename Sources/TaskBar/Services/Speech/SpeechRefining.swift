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
    /// Seconds spent waiting on the server, summed over requests.
    var serverSeconds: TimeInterval = 0
    var serverProcessIdentifier: Int32?

    var meanRequestSeconds: TimeInterval { requests == 0 ? 0 : serverSeconds / Double(requests) }
}

/// What the recorder needs of a second recogniser: be told a meeting began and ended, and turn a
/// segment's audio into text. Everything else (the server, its queue) is the implementation's.
protocol SpeechRefining: Sendable {
    /// A meeting begins. Starts what has to run, without waiting for it to be ready. False when it
    /// cannot run at all, in which case the meeting goes on without it.
    func begin() async -> Bool
    func refine(_ job: RefinementJob) async -> RefinementOutcome
    /// The meeting ended: what is queued is dropped and the server stops once it is idle.
    func end() async
    func statistics() async -> RefinementStatistics
}
