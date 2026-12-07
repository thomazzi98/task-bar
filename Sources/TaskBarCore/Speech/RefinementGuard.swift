import Foundation

/// What to do with Whisper's text for one stretch of speech, given what the live recogniser wrote.
///
/// Whisper is better at technical terms and worse at silence: on audio with no speech in it, it
/// writes the subtitles it was trained on ("Legendas pela comunidade Amara.org", "Thanks for
/// watching"). Apple's text is what the person saw and what the assistant may already have been
/// sent, so Whisper's replaces it only when it is plainly a transcription of the same speech.
public enum RefinementGuard {
    public enum Reason: String, Sendable, Equatable {
        /// Whisper wrote nothing, or only a sound tag such as `[BLANK_AUDIO]`.
        case empty
        case punctuationOnly
        /// A stock phrase Whisper writes over silence, that the live text does not say.
        case hallucination
        /// The same word or phrase over and over.
        case repetition
        /// Much less than the live recogniser heard.
        case tooShort
        /// Much more than the live recogniser heard, or more than anyone speaks in that time.
        case tooLong
        /// The same words, only the case or the punctuation differ: nothing to replace.
        case sameWords
    }

    public enum Verdict: Sendable, Equatable {
        case use(String)
        case keepLive(Reason)

        public var replacement: String? {
            if case .use(let text) = self { return text }
            return nil
        }
    }

    /// The thresholds, named so they can be read, tested and moved. On ten segments of synthetic
    /// Portuguese with English terms (5 to 18 seconds each) Whisper's text was between 0.95 and 1.07
    /// times as long as Apple's, and the fastest of it was about 13 letters a second. Real speech
    /// varies more, so these are wide margins, not a fit: they only refuse what no reading of the
    /// same speech could be. `--meeting-transcribe --whisper` prints the length ratio of every
    /// segment, to check them again on audio of your own.
    public struct Options: Sendable, Equatable {
        /// Whisper's text must have at least this share of the live text's letters and digits...
        public var minimumLengthRatio = 0.5
        /// ...and at most this multiple of them.
        public var maximumLengthRatio = 2.0
        /// A difference of this many letters is allowed whatever the ratio: two short words differ
        /// by more than half their length without anything being wrong.
        public var lengthAllowance = 8
        /// More letters and digits per second than this cannot be speech.
        public var maximumLettersPerSecond = 30.0
        /// This many of the same word in a row, or this share of a long text, is a loop.
        public var repeatedWordRun = 5
        public var repeatedWordShare = 0.6

        public init() {}
    }

    public static func judge(
        live: String,
        whisper: String,
        audioSeconds: TimeInterval,
        options: Options = Options()
    ) -> Verdict {
        let text = cleaned(whisper)
        let letters = significantCharacters(in: text)
        guard !text.isEmpty else { return .keepLive(.empty) }
        guard letters > 0 else { return .keepLive(.punctuationOnly) }

        let whisperWords = SpeechText.words(in: text)
        let liveWords = SpeechText.words(in: live)
        if isHallucination(whisperWords, liveWords: liveWords) { return .keepLive(.hallucination) }
        if isLoop(whisperWords, options: options) { return .keepLive(.repetition) }

        let liveLetters = significantCharacters(in: live)
        if liveLetters > 0 {
            let ratio = Double(letters) / Double(liveLetters)
            let difference = abs(letters - liveLetters)
            if ratio < options.minimumLengthRatio, difference > options.lengthAllowance { return .keepLive(.tooShort) }
            if ratio > options.maximumLengthRatio, difference > options.lengthAllowance { return .keepLive(.tooLong) }
        }
        if audioSeconds > 0, Double(letters) / audioSeconds > options.maximumLettersPerSecond, letters > options.lengthAllowance {
            return .keepLive(.tooLong)
        }
        if !SpeechText.differsMeaningfully(live, text) { return .keepLive(.sameWords) }
        return .use(text)
    }

    /// Whisper's text without the sound tags it puts in brackets: `[BLANK_AUDIO]`, `(música)`, `♪`.
    public static func cleaned(_ text: String) -> String {
        var result = text
        for (open, close) in [("[", "]"), ("(", ")"), ("*", "*")] {
            while let start = result.range(of: open),
                  let end = result.range(of: close, range: start.upperBound..<result.endIndex) {
                // Brackets in running text are rare, and a tag has no sentence in it.
                let inside = result[start.upperBound..<end.lowerBound]
                guard inside.split(whereSeparator: \.isWhitespace).count <= 3 else { break }
                result.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        result = result.replacingOccurrences(of: "♪", with: " ").replacingOccurrences(of: "♫", with: " ")
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Hallucinations

    /// Phrases whose presence anywhere marks the text: credits and calls to subscribe, which no one
    /// says in a meeting. Like the stock phrases below, they count only when the live text does not
    /// say them too: if both heard it, the person said it. Nothing here is a phrase that ordinary
    /// speech about software contains ("subscribe to the queue"), because the live recogniser, which
    /// misses English terms, is the one that would have to say it too.
    static let credits = [
        "amara org", "legendas pela comunidade", "legendado por", "traducao e legendas",
        "obrigado por assistir", "obrigada por assistir", "obrigado por ter assistido",
        "thanks for watching", "thank you for watching", "thank you so much for watching",
        "inscreva se no canal", "like and subscribe", "see you in the next video",
        "subscribe to my channel", "subscribe to our channel", "ate o proximo video", "subtitles by",
        "sous titres", "www mooji org"
    ]

    /// Phrases that are a whole answer on silence, and an ordinary thing to say in a conversation:
    /// they count only when the live text does not say them too.
    static let stockOnSilence = [
        "obrigado", "obrigada", "tchau", "thank you", "thanks", "bye", "you", "ok", "tudo bem"
    ]

    private static func isHallucination(_ words: [String], liveWords: [String]) -> Bool {
        if credits.contains(where: { says(words, $0) && !says(liveWords, $0) }) { return true }
        let joined = words.joined(separator: " ")
        guard stockOnSilence.contains(joined) else { return false }
        return !says(liveWords, joined)
    }

    /// Whether one piece of a result that came in several is only a stock phrase Whisper writes over
    /// silence, which the live text does not say. Joined with the others it would pass as part of
    /// the sentence, so a result in pieces is looked at piece by piece: a stretch of audio that has
    /// no speech in it ("Obrigado.", at the end) adds nothing and is left out.
    public static func isStockPhraseAlone(_ pieceText: String, live: String) -> Bool {
        let joined = SpeechText.words(in: cleaned(pieceText)).joined(separator: " ")
        guard stockOnSilence.contains(joined) else { return false }
        return !says(SpeechText.words(in: live), joined)
    }

    /// Whether `phrase` (words as `SpeechText.words` writes them) is in `words`, as whole words: "you"
    /// is not in "your".
    private static func says(_ words: [String], _ phrase: String) -> Bool {
        " \(words.joined(separator: " ")) ".contains(" \(phrase) ")
    }

    private static func isLoop(_ words: [String], options: Options) -> Bool {
        guard words.count >= options.repeatedWordRun else { return false }
        var run = 1
        for index in 1..<words.count {
            run = words[index] == words[index - 1] ? run + 1 : 1
            if run >= options.repeatedWordRun { return true }
        }
        guard words.count >= 6 else { return false }
        let counts = Dictionary(grouping: words, by: { $0 }).mapValues(\.count)
        return Double(counts.values.max() ?? 0) / Double(words.count) >= options.repeatedWordShare
    }

    private static func significantCharacters(in text: String) -> Int {
        text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
    }
}

/// Comparing two writings of the same speech.
public enum SpeechText {
    /// Lowercase words without accents, for comparing and for matching phrases.
    public static func words(in text: String) -> [String] {
        EchoFilter.normalizedWords(in: text)
    }

    /// Whether `new` says something other than `old`. Case, accents, punctuation and spacing are
    /// not saying something else ("e-mail" and "email" are the same), so a line that Whisper only
    /// re-punctuated is not worth replacing or correcting.
    public static func differsMeaningfully(_ old: String, _ new: String) -> Bool {
        words(in: old).joined() != words(in: new).joined()
    }

    /// How many times `term` is written in `text`, as the words it is made of in a row: case,
    /// accents, punctuation and spacing do not matter ("pull-request" is "pull request"), and a plural
    /// counts. For measuring how many of the terms a conversation is known to contain a recogniser got.
    public static func occurrences(of term: String, in text: String) -> Int {
        let wanted = words(in: term)
        let found = words(in: text)
        guard !wanted.isEmpty, found.count >= wanted.count else { return 0 }
        var count = 0
        var index = 0
        while index + wanted.count <= found.count {
            let matches = wanted.indices.allSatisfy { offset in
                let word = found[index + offset]
                return word == wanted[offset] || (offset == wanted.count - 1 && word == wanted[offset] + "s")
            }
            if matches {
                count += 1
                index += wanted.count
            } else {
                index += 1
            }
        }
        return count
    }
}
