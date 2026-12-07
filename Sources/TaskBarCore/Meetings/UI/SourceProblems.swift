import Foundation

/// What is wrong with each audio source right now, in words for the person.
///
/// A source reports a lot of ordinary status (the device it opened, "Restarting…", the speech model
/// downloading). Only a failure belongs here: a side that stopped capturing, whose recogniser could
/// not start, or that never started. The live views turn it into a banner, because without it a
/// meeting looks healthy while one side is silently missing from the transcript.
public struct SourceProblems: Equatable, Sendable {
    public private(set) var reasons: [MeetingSpeaker: String] = [:]

    public init() {}

    public var isEmpty: Bool { reasons.isEmpty }

    /// Sets or, with nil or a blank text, clears the problem of one side.
    public mutating func set(_ reason: String?, for speaker: MeetingSpeaker) {
        let text = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        reasons[speaker] = text.isEmpty ? nil : text
    }

    /// What each side is called in a notice. It names the source and not the person: led by the
    /// other party's name, "Ana: No audio is arriving" reads as something Ana said.
    public static func label(for speaker: MeetingSpeaker) -> String {
        switch speaker {
        case .me: "Microphone"
        case .them: "Mac audio"
        }
    }

    /// The banner's text: one line per affected side, led by its source, the microphone first.
    /// Nil while nothing is wrong.
    public func notice() -> String? {
        let affected = MeetingSpeaker.allCases.compactMap { speaker in
            reasons[speaker].map { (speaker, $0) }
        }
        return affected.isEmpty ? nil : affected.map { "\(Self.label(for: $0.0)): \($0.1)" }.joined(separator: "\n")
    }

    /// These problems, with `other`'s filling in the sides that have none here.
    public func filling(from other: SourceProblems) -> SourceProblems {
        var merged = self
        for (speaker, reason) in other.reasons where merged.reasons[speaker] == nil {
            merged.reasons[speaker] = reason
        }
        return merged
    }
}
