import Foundation

/// What the detail view of a saved meeting says, quietly, about who wrote its transcript. Nothing
/// when it is Apple's recogniser alone, which is the usual case and not worth a line.
public enum TranscriptEngineNote {
    public static func text(for stats: MeetingTranscriptStats) -> String? {
        stats.refinedSegments > 0 ? "Improved with \(name(of: stats.refinedBy))" : nil
    }

    /// The tooltip: how much was rewritten, and where the original wording is.
    public static func help(for stats: MeetingTranscriptStats) -> String {
        let name = name(of: stats.refinedBy)
        let lines = stats.refinedSegments == 1 ? "1 line" : "\(stats.refinedSegments) lines"
        return "\(name) rewrote \(lines) of this transcript a moment after Apple's recogniser wrote them. Apple's own wording stays in the meeting's journal."
    }

    private static func name(of engine: String?) -> String {
        switch engine {
        case SegmentRefinement.whisper?, nil: "Whisper"
        case let other?: other.prefix(1).uppercased() + other.dropFirst()
        }
    }
}
