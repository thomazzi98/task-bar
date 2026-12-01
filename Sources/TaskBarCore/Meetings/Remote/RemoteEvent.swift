import Foundation

/// Why the page's stream was ended by the Mac. The page shows `message` and does not try again.
public enum RemoteEndReason: String, Codable, Sendable {
    case meetingEnded = "meeting-ended"
    case turnedOff = "turned-off"
    case newLink = "new-link"
    case sleep
    case networkChanged = "network-changed"
    case failed

    public var message: String {
        switch self {
        case .meetingEnded: "The meeting ended."
        case .turnedOff: "Sharing was turned off on the Mac."
        case .newLink: "This link was replaced. Scan the new code on the Mac."
        case .sleep: "The Mac went to sleep, so sharing stopped."
        case .networkChanged: "The Mac's network changed, so sharing stopped."
        case .failed: "Sharing stopped."
        }
    }
}

/// A message to the page, in the order the page must apply them.
public enum RemoteEvent: Equatable, Sendable {
    /// Every answer there is, oldest first. The first thing a connection gets.
    case snapshot([RemoteAnswer])
    /// One answer, whole: a new one, or one that changed in more than its text growing.
    case answer(RemoteAnswer)
    /// More text for an answer, which the page appends when its own text is `from` units long. It
    /// counts UTF-16 units, which is how the page's strings are measured.
    case delta(id: String, from: Int, text: String)
    case ended(RemoteEndReason)
    /// Sent now and then, so the page can tell a connection that has died from a meeting that is quiet.
    case ping

    public var name: String {
        switch self {
        case .snapshot: "snapshot"
        case .answer: "answer"
        case .delta: "delta"
        case .ended: "ended"
        case .ping: "ping"
        }
    }

    /// The JSON the event carries.
    public var json: String {
        switch self {
        case .snapshot(let answers): Self.encode(Snapshot(answers: answers))
        case .answer(let answer): Self.encode(answer)
        case .delta(let id, let from, let text): Self.encode(Delta(id: id, from: from, text: text))
        case .ended(let reason): Self.encode(Ended(reason: reason, message: reason.message))
        case .ping: "{}"
        }
    }

    /// The event as the bytes of a Server-Sent Events frame.
    public var frame: Data {
        RemoteEventStream.frame(event: name, data: json)
    }

    private struct Snapshot: Encodable { var answers: [RemoteAnswer] }
    private struct Delta: Encodable { var id: String; var from: Int; var text: String }
    private struct Ended: Encodable { var reason: RemoteEndReason; var message: String }

    private static func encode(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// What the page has been sent, and the events that bring it up to date with what the Mac has now.
///
/// Answers stream in as text that grows, so most updates are `delta`s of the new text only. The
/// rest of what changes about an answer (its state, the line saying what it is doing) goes whole,
/// and so does text that did not just grow, such as the visible text restarting after a tool turn.
public struct RemoteFeed: Sendable {
    /// The most answers kept. A meeting can ask for more; the phone shows the latest ones.
    public static let maxAnswers = 40

    public private(set) var answers: [RemoteAnswer] = []

    public init() {}

    /// The most a snapshot may weigh as the bytes of its event. Forty answers of up to twenty
    /// thousand characters each could be several times what a connection may have waiting before it
    /// is cut (see `MeetingRemoteServer`), and a phone that is cut for the size of what it was first
    /// sent reconnects, is sent the same, and is cut again.
    public static let snapshotByteBudget = 128 * 1024

    /// What a connection that has just arrived is sent first.
    public var snapshot: RemoteEvent { Self.snapshot(of: answers) }

    /// A snapshot of `answers` that fits `snapshotByteBudget`: the oldest answers are left out until
    /// it does, so a phone that arrives late in a long meeting has fewer earlier answers to page
    /// back through. The newest is always kept, because the answer being written is the one the
    /// page needs for the updates that follow; one answer is capped well under what a connection may
    /// have waiting.
    public static func snapshot(of answers: [RemoteAnswer]) -> RemoteEvent {
        // An answer's own JSON is its share of the array in the snapshot's: the same bytes, plus a comma.
        var size = RemoteEvent.snapshot([]).frame.count
        var kept = 0
        for answer in answers.reversed() {
            let share = RemoteEvent.answer(answer).json.utf8.count + (kept > 0 ? 1 : 0)
            if kept > 0, size + share > snapshotByteBudget { break }
            size += share
            kept += 1
        }
        return .snapshot(Array(answers.suffix(kept)))
    }

    /// Takes the Mac's answers as they are now and returns what the page must be told.
    public mutating func update(with latest: [RemoteAnswer]) -> [RemoteEvent] {
        let next = Array(latest.suffix(Self.maxAnswers))
        defer { answers = next }

        // Answers only ever join the end. Anything else (one removed, the list replaced, the oldest
        // pushed out by a new one) is told as a new snapshot, which the page takes in place of what it
        // had, and which is held to the same budget as the first.
        guard next.count >= answers.count, zip(answers, next).allSatisfy({ $0.id == $1.id }) else {
            return next == answers ? [] : [Self.snapshot(of: next)]
        }

        var events: [RemoteEvent] = []
        for (old, new) in zip(answers, next) where old != new {
            events.append(Self.change(from: old, to: new))
        }
        for added in next.dropFirst(answers.count) { events.append(.answer(added)) }
        return events
    }

    private static func change(from old: RemoteAnswer, to new: RemoteAnswer) -> RemoteEvent {
        var grown = old
        grown.text = new.text
        guard grown == new, new.text.utf16.count > old.text.utf16.count, new.text.utf16.starts(with: old.text.utf16) else {
            return .answer(new)
        }
        let boundary = new.text.utf16.index(new.text.utf16.startIndex, offsetBy: old.text.utf16.count)
        return .delta(id: new.id, from: old.text.utf16.count, text: String(new.text[boundary...]))
    }
}
