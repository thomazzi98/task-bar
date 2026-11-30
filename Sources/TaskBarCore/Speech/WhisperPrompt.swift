import Foundation

/// The initial prompt that goes with a request: the terms Whisper should spell the way they are
/// written. The user's glossary first, then, for a Portuguese call, the list the assistant is told to
/// expect.
///
/// Measured on 26 Portuguese sentences with 69 English terms read by a synthetic voice, a prompt of
/// the built-in list took the share of terms found from 83 to 90 percent, and a longer glossary of
/// 60 terms gave the same on real speech. The model reads at most 224 tokens of it, so the text is
/// cut by whole terms to a length that is safely inside that.
public enum WhisperPrompt {
    /// Characters, not tokens: terms are short English words, about three characters to a token with
    /// the separators, which keeps this under 224 tokens with room to spare.
    public static let maximumCharacters = 500
    /// A glossary line longer than this is a sentence, not a term.
    static let maximumTermLength = 40

    public static func make(glossary: String, language: MeetingLanguage, builtIn: [String] = MeetingPrompt.termsToExpect) -> String? {
        var terms = glossaryTerms(in: glossary)
        if language == .portugueseBrazil { terms += builtIn }

        var seen = Set<String>()
        var chosen: [String] = []
        var length = 0
        for term in terms {
            let key = term.lowercased()
            guard seen.insert(key).inserted else { continue }
            let added = term.count + 2
            guard length + added <= maximumCharacters else { break }
            chosen.append(term)
            length += added
        }
        return chosen.isEmpty ? nil : chosen.joined(separator: ", ")
    }

    /// The terms in a free-text glossary: one per line or per comma, and when a line explains the
    /// term ("SLA - service level agreement", "SLA: o acordo de nível de serviço") only what comes
    /// before the explanation.
    public static func glossaryTerms(in glossary: String) -> [String] {
        var terms: [String] = []
        for line in glossary.components(separatedBy: .newlines) {
            for piece in line.components(separatedBy: CharacterSet(charactersIn: ",;")) {
                var term = piece.trimmingCharacters(in: CharacterSet(charactersIn: " \t-*•#>"))
                for separator in [" - ", " – ", " — ", ": ", " = ", " ("] {
                    if let range = term.range(of: separator) { term = String(term[..<range.lowerBound]) }
                }
                term = term.trimmingCharacters(in: .whitespaces)
                if !term.isEmpty, term.count <= maximumTermLength { terms.append(term) }
            }
        }
        return terms
    }
}
