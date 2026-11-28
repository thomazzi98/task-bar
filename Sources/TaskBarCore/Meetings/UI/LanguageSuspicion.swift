import Foundation

/// How sure the recogniser has been of what it wrote, over the speech heard so far in the current
/// language.
public struct RecognitionConfidence: Sendable, Equatable {
    /// Seconds of speech these results cover.
    public private(set) var speechSeconds: TimeInterval = 0
    private var weightedSum = 0.0
    private var characters = 0

    public init() {}

    /// Adds one final result: the speech it covers, the mean confidence over its text and how many
    /// characters that text has, which is what weighs it against the others.
    public mutating func add(speechSeconds seconds: TimeInterval, confidence: Double, characters count: Int) {
        guard seconds > 0, count > 0, confidence.isFinite else { return }
        speechSeconds += seconds
        weightedSum += confidence * Double(count)
        characters += count
    }

    /// The mean confidence, weighted by how much text each result had. Nil before anything was heard.
    public var mean: Double? {
        characters > 0 ? weightedSum / Double(characters) : nil
    }
}

/// Whether the language a meeting is transcribed in looks wrong.
///
/// What it rests on was measured, not assumed (`--transcribe-confidence`, on speech made by `say`):
/// Portuguese read with the English model had a mean confidence of 0.16 and 0.26, against 0.89 and
/// 0.96 for the same audio in Portuguese, so there is a gap of more than 0.6 to put a threshold in.
/// English read with the Portuguese model scored 0.76 and 0.80 against 0.90 and 0.96, which is too
/// close to tell from a difficult recording of the right language. So only the English model is
/// watched: it is the case that produces English-looking nonsense from a Portuguese call, and the
/// threshold sits well below anything a correct language scored.
public enum LanguageSuspicion {
    /// Speech that must have been heard before the confidence says anything.
    public static let minimumSpeech: TimeInterval = 20
    /// Under this mean confidence the English model is almost certainly listening to Portuguese.
    public static let threshold = 0.5

    /// The language to offer instead, or nil when the current one looks right (or cannot be judged).
    public static func suggestion(for language: MeetingLanguage, confidence: RecognitionConfidence) -> MeetingLanguage? {
        guard language == .englishUS, confidence.speechSeconds >= minimumSpeech,
              let mean = confidence.mean, mean < threshold
        else { return nil }
        return .portugueseBrazil
    }

    /// "This may not be English. Switch to Portuguese?"
    public static func question(current: MeetingLanguage, suggested: MeetingLanguage) -> String {
        "This may not be \(plainName(current)). Switch to \(plainName(suggested))?"
    }

    public static func plainName(_ language: MeetingLanguage) -> String {
        switch language {
        case .englishUS: "English"
        case .portugueseBrazil: "Portuguese"
        }
    }
}
