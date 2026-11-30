import Foundation

/// Which audio source a piece of speech came from.
public enum MeetingSpeaker: String, Codable, Sendable, CaseIterable {
    /// The user's microphone.
    case me
    /// Everything the Mac plays, which can be several people.
    case them
}

/// A language the on-device recogniser can be asked to listen for.
public enum MeetingLanguage: String, Codable, Sendable, CaseIterable {
    case portugueseBrazil = "pt-BR"
    case englishUS = "en-US"

    /// How the language names itself, for pickers.
    public var displayName: String {
        switch self {
        case .portugueseBrazil: "Português (Brasil)"
        case .englishUS: "English (US)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .portugueseBrazil: "PT"
        case .englishUS: "EN"
        }
    }

    /// The name to use inside a prompt, where a model has to be told which language to answer in.
    public var englishName: String {
        switch self {
        case .portugueseBrazil: "Brazilian Portuguese"
        case .englishUS: "English"
        }
    }

    public var locale: Locale { Locale(identifier: rawValue) }
}

/// One recognised word (or a word with its punctuation attached) and when it was said.
///
/// It encodes as `[start, end, "text"]` so a journal line with hundreds of words stays short.
public struct TimedWord: Codable, Sendable, Equatable {
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String

    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        start = try container.decode(TimeInterval.self)
        end = try container.decode(TimeInterval.self)
        text = try container.decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(start)
        try container.encode(end)
        try container.encode(text)
    }
}

/// What a second recogniser made of a segment, kept with the segment so that nothing is lost and
/// the choice can be audited: the text it replaced, and who wrote the text that stands.
public struct SegmentRefinement: Codable, Sendable, Equatable {
    /// The engine that wrote the segment's `text` now (`"whisper"`).
    public var engine: String
    /// What the live recogniser wrote, which `text` replaced.
    public var original: String

    public static let whisper = "whisper"

    public init(engine: String, original: String) {
        self.engine = engine
        self.original = original
    }
}

/// A finalized piece of speech from one source. Volatile (still changing) results never become
/// segments; they are shown live and then replaced by the segment that follows them.
public struct TranscriptSegment: Codable, Sendable, Equatable, Identifiable {
    public var speaker: MeetingSpeaker
    /// Per speaker, starting at 0, in the order the segments were finalized.
    public var sequence: Int
    /// Seconds since the meeting started.
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String
    public var language: MeetingLanguage
    /// Per-word timing. May be empty, in which case word times are interpolated from the
    /// segment's own range. They are the live recogniser's, and stay so when a second pass replaces
    /// `text`: the echo filter works on those words and times.
    public var words: [TimedWord]
    /// Set when a second recogniser rewrote the segment after it was final.
    public var refinement: SegmentRefinement?

    public var id: String { "\(speaker.rawValue)-\(sequence)" }

    /// What the live recogniser wrote, whether or not a second pass has replaced it since.
    public var recognizedText: String { refinement?.original ?? text }

    /// This segment with `text` replacing what stood, the live text kept in `refinement`. A second
    /// replacement keeps the first original: what the live recogniser wrote is never overwritten.
    public func replacingText(with text: String, by engine: String) -> TranscriptSegment {
        var revised = self
        revised.refinement = SegmentRefinement(engine: engine, original: recognizedText)
        revised.text = text
        return revised
    }

    public init(
        speaker: MeetingSpeaker,
        sequence: Int,
        start: TimeInterval,
        end: TimeInterval,
        text: String,
        language: MeetingLanguage = .englishUS,
        words: [TimedWord] = [],
        refinement: SegmentRefinement? = nil
    ) {
        self.speaker = speaker
        self.sequence = sequence
        self.start = start
        self.end = end
        self.text = text
        self.language = language
        self.words = words
        self.refinement = refinement
    }
}

/// What to call each side of the conversation in everything that reads like a script.
public struct SpeakerNames: Sendable, Equatable {
    public var me: String
    public var them: String

    public init(me: String = "Me", them: String = "Them") {
        self.me = me
        self.them = them
    }

    public func name(for speaker: MeetingSpeaker) -> String {
        switch speaker {
        case .me: me
        case .them: them
        }
    }
}
