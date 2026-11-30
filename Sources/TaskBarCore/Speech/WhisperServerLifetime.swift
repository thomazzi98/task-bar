import Foundation

/// When the one `whisper-server` should be running: what has happened, and the time, in; keep it,
/// let it linger, or stop it, out. Pure, so every way a use of the server can end is tested without
/// starting a process (the server is about 750 MB while it runs).
///
/// A server is needed while a meeting records (a paused one holds it for a few minutes, not for as
/// long as the pause lasts) and while a request is waiting or being answered. A
/// dictation warms it before the person has said a word, and whatever ends that dictation (a request,
/// or nothing at all: an empty one, a keystroke in the field, a recogniser that failed to start) must
/// say so, because only then does the clock for stopping it start.
public struct WhisperServerLifetime: Sendable, Equatable {
    /// How long the server stays up after the last dictation, in case there is another.
    public static let defaultDictationLinger: TimeInterval = 60
    /// The longest a dictation keeps the server up before it has ended: the most audio dictation
    /// keeps (ten minutes) and the linger. A dictation that never reports its end therefore costs a
    /// bounded time, not the rest of the session.
    public static let defaultOpenDictationLimit: TimeInterval = 660
    /// How long a meeting may stay paused before the server is stopped. Nothing is said while it is
    /// paused, so nothing is sent; a short pause is not worth loading the model again for, a long one
    /// is not worth holding 750 MB for.
    public static let defaultPauseLinger: TimeInterval = 300

    public enum Verdict: Sendable, Equatable {
        /// A meeting is recording or a request is waiting: leave it running.
        case needed
        /// Nothing needs it now, and it may stop once this time has come (`ProcessInfo.systemUptime`)
        /// if nothing has used it since.
        case lingering(until: TimeInterval)
        /// Nothing needs it and nothing used it lately: stop it, or leave it stopped.
        case unneeded
    }

    public let dictationLinger: TimeInterval
    public let openDictationLimit: TimeInterval
    public let pauseLinger: TimeInterval

    private var meetingIsRecording = false
    /// When the meeting was paused, while it is.
    private var meetingPausedSince: TimeInterval?
    /// When a dictation warmed the server and has not ended since.
    private var dictationOpenSince: TimeInterval?
    private var lastDictationUse: TimeInterval?

    public init(
        dictationLinger: TimeInterval = defaultDictationLinger,
        openDictationLimit: TimeInterval = defaultOpenDictationLimit,
        pauseLinger: TimeInterval = defaultPauseLinger
    ) {
        self.dictationLinger = dictationLinger
        self.openDictationLimit = max(openDictationLimit, dictationLinger)
        self.pauseLinger = pauseLinger
    }

    /// A meeting has begun and not ended, paused or not.
    public var isMeetingActive: Bool { meetingIsRecording }
    public var isMeetingPaused: Bool { meetingPausedSince != nil }
    /// A dictation warmed the server and has not said it ended.
    public var hasOpenDictation: Bool { dictationOpenSince != nil }

    // MARK: Meetings

    public mutating func beginMeeting() {
        meetingIsRecording = true
        meetingPausedSince = nil
    }

    public mutating func endMeeting() {
        meetingIsRecording = false
        meetingPausedSince = nil
    }

    /// The meeting is paused: it stops needing the server once `pauseLinger` has passed. Pausing a
    /// meeting that is not recording, or already paused, changes nothing.
    public mutating func pauseMeeting(at time: TimeInterval) {
        guard meetingIsRecording, meetingPausedSince == nil else { return }
        meetingPausedSince = time
    }

    /// The meeting records again, and needs the server for good. The caller starts it if the pause
    /// outlasted the linger and it was stopped.
    public mutating func resumeMeeting() {
        meetingPausedSince = nil
    }

    // MARK: Dictation

    /// A dictation begins and the server is started for it.
    public mutating func dictationWarmed(at time: TimeInterval) {
        dictationOpenSince = time
        lastDictationUse = time
    }

    /// A dictation asks for a transcription, or the server is used for one: it is over, and the
    /// linger counts from now.
    public mutating func dictationUsed(at time: TimeInterval) {
        dictationOpenSince = nil
        lastDictationUse = time
    }

    /// A dictation ended without (or after) a request. True when one had warmed the server, which is
    /// when there is something to stop; a dictation that never warmed it changes nothing.
    @discardableResult
    public mutating func dictationEnded(at time: TimeInterval) -> Bool {
        guard dictationOpenSince != nil else { return false }
        dictationUsed(at: time)
        return true
    }

    // MARK: Verdict

    /// What to do with the server at `time`, given how many requests are waiting or being answered.
    public func verdict(at time: TimeInterval, pendingRequests: Int) -> Verdict {
        if (meetingIsRecording && meetingPausedSince == nil) || pendingRequests > 0 { return .needed }

        let holds = [
            meetingPausedSince.map { $0 + pauseLinger },
            dictationOpenSince.map { $0 + openDictationLimit },
            lastDictationUse.map { $0 + dictationLinger }
        ].compactMap { $0 }
        guard let holdUntil = holds.max(), time < holdUntil else { return .unneeded }
        return .lingering(until: holdUntil)
    }
}
