import Foundation

/// How far the "Them" channel counts as settled for the echo filter while nobody on the other side
/// is speaking.
///
/// The filter keeps a "Me" segment pending until "Them" is known to be finished
/// `EchoFilter.Options.settleMargin` seconds past its end. The recogniser only reports that when a
/// final result arrives, so while the other side just listens the user's own last words would stay
/// hidden from the assistant until they speak again, which can be the length of a whole answer.
///
/// An echo of "Them" can only match "Me" words within `earliestOffset...latestOffset` of a "Them"
/// word, and "Them" speech shows as unfinished text within about 1.2 s of being said (the first
/// volatile result, measured on a file played in real time). So when "Them" has no unfinished text,
/// nothing newer than `quietMargin` seconds ago can still change what an older "Me" segment is,
/// and a "Me" segment is released `settleMargin + quietMargin` seconds after it ends.
public enum ThemSettling {
    /// Longer than the recogniser takes to show the first words of a new phrase, so speech that has
    /// begun but has not appeared yet is never mistaken for silence.
    public static let quietMargin: TimeInterval = 2.0

    /// The meeting time up to which the filter may treat "Them" as finished.
    ///
    /// - Parameters:
    ///   - reported: What the recogniser has finalized through.
    ///   - hasUnfinishedText: "Them" has words that are still being recognised, whose final form can
    ///     still land anywhere before them. Nothing is assumed then.
    ///   - now: The meeting time of the request.
    public static func finalizedThrough(reported: TimeInterval, hasUnfinishedText: Bool, now: TimeInterval) -> TimeInterval {
        hasUnfinishedText ? reported : max(reported, now - quietMargin)
    }
}
