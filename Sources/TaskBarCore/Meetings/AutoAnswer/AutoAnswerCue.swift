import Foundation

/// Which of the other side's questions are worth an answer without being asked for.
///
/// `QuestionCue` only has to decide whether to draw an accent bar, so it takes anything that ends
/// in a question mark. Answering by itself spends tokens on every hit, and "tudo bem?" or "can you
/// hear me?" are questions nobody needs a suggested reply to. This rule is stricter and is used
/// only by the automatic trigger; the visual mark does not change.
///
/// It reads the way a call is spoken: the recogniser's text is full of leading "so" and "então",
/// of names and of tags such as "né?" and "right?". Social phrases are matched as a whole sentence
/// (after those are set aside), so a real question that happens to contain one is kept.
public enum AutoAnswerCue {
    /// The fewest words, after fillers and a name are set aside, that a question needs: two words
    /// ("Why not?", "Quanto custa?") lean too much on what came before.
    public static let minimumWords = 3

    /// The question to answer in `text`: its last sentence that is worth answering, among the ones
    /// that close it. Nil when the text does not end in a question, or when what it asks is a
    /// greeting, a check that the call works, a tag or a rhetorical turn of phrase.
    ///
    /// A turn can hold several sentences and ends up with a pleasantry after the real question
    /// ("Qual é o prazo? Entendeu?"), so every question at its end is looked at, newest first.
    public static func question(in text: String) -> String? {
        guard QuestionCue.isQuestion(text) else { return nil }
        let sentences = sentences(in: text.trimmingCharacters(in: QuestionCue.trailing))
        var run: [String] = []
        for sentence in sentences.reversed() {
            guard sentence.hasSuffix("?") else { break }
            run.append(sentence)
        }
        return run.first(where: isWorthAnswering)
    }

    /// Whether `sentence`, which ends in a question mark, is a real question: not a greeting, not
    /// a check that people can hear or see, not "né?" or "right?", not rhetorical.
    public static func isWorthAnswering(_ sentence: String) -> Bool {
        let original = strippingLeadingNames(from: quotedPart(of: sentence.trimmingCharacters(in: QuestionCue.trailing)))
        let core = withoutFillers(normalizedWords(original))
        guard core.count >= minimumWords else { return false }
        let joined = core.joined(separator: " ")
        if socialPattern.firstMatch(in: joined, range: NSRange(joined.startIndex..., in: joined)) != nil { return false }
        return !endsWithTag(core, original: original)
    }

    // MARK: Sentences

    /// The sentences of `text`, each with its closing punctuation. A full stop inside a number or an
    /// abbreviation without a space after it does not end one.
    static func sentences(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            current.append(character)
            if ".!?\u{2026}".contains(character) {
                // The mark can be followed by more of itself and by a closing quote.
                while index + 1 < characters.count, ".!?\u{2026}\"'\u{201D}\u{2019}\u{00BB}".contains(characters[index + 1]) {
                    index += 1
                    current.append(characters[index])
                }
                if index + 1 >= characters.count || characters[index + 1].isWhitespace {
                    let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !sentence.isEmpty { result.append(sentence) }
                    current = ""
                }
            }
            index += 1
        }
        let rest = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { result.append(rest) }
        return result
    }

    // MARK: Words

    /// Lowercase words without accents or apostrophes ("how's" is "hows", "né" is "ne"), so one
    /// spelling of each phrase serves what the recogniser writes in either language.
    static func normalizedWords(_ text: String) -> [String] {
        let folded = text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
        return folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Words that open or close a sentence without being what it asks.
    private static let leadingFillers: Set<String> = [
        "ok", "okay", "entao", "e", "ai", "bom", "bem", "hey", "hi", "hello", "oi", "ola", "so", "well", "then", "now",
        "alright", "listen", "look", "olha", "veja", "tipo", "assim", "gente", "pessoal", "galera", "guys", "folks",
        "everyone", "everybody", "bora", "agora", "mas", "but", "and", "also", "entonces", "pois", "olhem", "escuta"
    ]
    private static let trailingFillers: Set<String> = [
        "pessoal", "galera", "gente", "everyone", "everybody", "guys", "folks", "team", "please", "por", "favor", "pf"
    ]

    /// `words` without the fillers around them.
    private static func withoutFillers(_ words: [String]) -> [String] {
        var core = words[...]
        while let first = core.first, leadingFillers.contains(first) { core = core.dropFirst() }
        while let last = core.last, trailingFillers.contains(last) { core = core.dropLast() }
        return Array(core)
    }

    // MARK: Social phrases

    /// Whole sentences (once fillers are set aside) that are a greeting, a check that the call
    /// works, an offer to start, "any questions?" or a rhetorical turn of phrase. Written without
    /// accents, apostrophes or punctuation, as `normalizedWords` produces them.
    private static let socialPhrases: [String] = [
        // Portuguese: how are you, is everything fine.
        "tudo (bem|certo|joia|tranquilo|bom|ok)( com (voce|voces|vc|vcs|ele|ela|eles|elas))?( ai| por ai| por ae)?",
        "(esta|ta|estao|tao) (tudo )?(bem|certo|ok|bom|joia|tranquilo|beleza|claro)( ai| por ai| com voce| com voces| pra voce| para voce)?",
        "(esta|ta) bom( assim| pra voce| para voce| pra voces| para voces)?",
        "como (voce |vc )?(esta|vai|estao|vao|anda|andam)( voce| voces| indo| tudo| por ai| hoje| agora)?",
        "como (foi|esta sendo|esta indo) (o|a|seu|sua|o seu|a sua) (fim de semana|final de semana|dia|semana|feriado|ferias)",
        // Portuguese: can you hear or see me, is the screen shared, are you there.
        "(voce|voces|vc|vcs) (me )?(escuta|escutam|ouve|ouvem|ouvindo|escutando|esta me ouvindo|estao me ouvindo|esta me escutando|estao me escutando|esta ouvindo|estao ouvindo)( bem| direito| agora| claramente| bem agora)?",
        "(voce |voces |vc |vcs )?(consegue|conseguem|da|podem|pode) (pra |para )?(me )?(ouvir|escutar)( bem| direito| agora| claramente)?",
        "(voce |voces |vc |vcs )?(consegue|conseguem|da|podem|pode) (pra |para )?(ver|enxergar)( a| minha| a minha)? tela( compartilhada)?",
        "(todo mundo|todos|todas|todo o mundo)( aqui| ai)? (ja )?(entrou|entraram|chegou|chegaram|conectou|conectaram|esta aqui|estao aqui)( aqui| ai)?",
        "(voce|voces|vc|vcs) (esta|estao) (me )?(vendo|enxergando|ouvindo)( a| minha| a minha)?( tela)?",
        "(esta|estao) (vendo|enxergando|aparecendo|compartilhando)( a| minha| a minha)? tela",
        "(minha |meu |o |a )?(tela|audio|som|video|microfone|camera|conexao) (esta|ta) (aparecendo|ok|bom|boa|funcionando|visivel|audivel|certo|certa|legal|clara|claro)",
        "(esta|ta|estao|tao) (todo mundo|todos|tudo|todos voces) (aqui|ai|presente|presentes|pronto|prontos|certo|certos|bem)",
        "(esta|ta|estao|tao) (pronto|prontos|pronta|prontas)( para comecar| pra comecar)?",
        "(voce|voces|vc|vcs)? ?(esta|estao) (ai|la|por ai|por ae|conosco|com a gente)",
        "(alguem|ainda) (esta|ta|estao|tao)? ?(ai|la|por ai|por ae)",
        "(podemos|vamos|posso|pode|podem|bora) (comecar|iniciar|seguir|continuar|prosseguir|avancar|ir|la|fechar|encerrar|terminar)( agora| entao| por aqui| a reuniao| a call)?",
        "(posso|podemos|pode) (compartilhar|apresentar|mostrar)( a| minha| a minha)?( tela| apresentacao)?",
        // Portuguese: did that make sense, any questions.
        "(entendeu|entenderam|entende|entendem|compreendeu|ficou claro|fica claro|faz sentido|fez sentido|ta claro|esta claro|combinado|certo|ok|okay|beleza|blz|ne|nao e|sabe|sabem|viu|ta bom|tudo certo|correto|exato|isso|nao|sim)( pra voce| para voce| pra voces| para voces| ate aqui| isso| pra todo mundo)?",
        "(alguma|mais alguma|algum|alguem tem( alguma)?|tem( mais)?( alguma)?|ficou alguma|restou alguma|sobrou alguma) (duvida|pergunta|questao|duvidas|perguntas|questoes)( ate aqui| sobre isso| sobre isto| por enquanto)?",
        "(alguem|mais alguem) (quer|gostaria de|tem algo pra|tem algo para|quer mais) (falar|comentar|acrescentar|adicionar|dizer)( algo| alguma coisa| mais alguma coisa)?",
        "(voce |voces |vc )?sabe(m)? (o que|do que) (eu )?(quero dizer|estou falando|to falando|estou dizendo|to dizendo)",
        // Portuguese: rhetorical.
        "quem (diria|imaginaria|poderia imaginar|ia imaginar|ia dizer)",
        "o que (eu )?(posso|vou|poderia) (dizer|fazer)",
        "(voce|voces|vc|vcs) (nao )?(acredita|acreditam|acha|acham|concorda|concordam|imagina|imaginam)( nisso| disso)?",
        "(consegue|conseguem) (acreditar|imaginar)( nisso| disso)?",
        "(e|eh) (mesmo|verdade|isso|isso mesmo)",
        "nao (e|eh) (mesmo|verdade|isso mesmo)",
        // English: how are you.
        "how (are you|are you doing|are things|is it going|is everyone|is everybody|are we doing|have you been|was your weekend|was the weekend|is your day|is your week|are you guys|are you all|is everything|goes it|is life|was your day|was your holiday|was your vacation)( today| doing| going| this morning| this afternoon| this week| lately| so far| there| guys| all)?",
        "how (is|are|was) (your|the) (day|week|weekend|morning|afternoon|evening|holiday|vacation|trip|flight|family|kids)( going| been| so far)?",
        "(hows|how is) (it going|everything|everyone|your day|your week|life|things|the family|the weather|the weekend|your morning|your afternoon)( going| been| so far| over there| there)?",
        "whats up( with you)?",
        // English: can you hear or see me, is everyone here.
        "(can|could|do|did|are|will|would) (you|everyone|everybody|anyone|anybody|someone|somebody|yall|you all|you guys|all of you|we) (all )?(hear|see|read|view)( me| us| it| this| that| my screen| the screen| my whole screen| the slides| my slides| the deck)?( ok| okay| fine| well| clearly| alright| all right| now| properly| right| there| good)?",
        "(are|is) (you|everyone|everybody) (able to |still )?(hearing|seeing|hear|see)( me| us| it| my screen| the screen)?( ok| okay| fine| well| clearly| now)?",
        "(am i|are we|is it|is this) (audible|muted|unmuted|sharing|visible|live|recording|coming through|breaking up|working)( ok| okay| now| yet| clearly| fine)?",
        "(is|are) (my|the|this|our) (audio|sound|screen|mic|microphone|camera|video|connection|slide|slides|deck|presentation)( sharing| showing| coming through)? (ok|okay|working|good|fine|clear|visible|showing|coming through|loud enough|big enough|readable|up|on|there)( now| to you| for you| for everyone)?",
        "(are|r) you (still )?(there|here|with me|with us|ready|on|listening|following|muted)( now| yet| still)?",
        "(is|are) (everyone|everybody|we|they|all) (here|ready|good|set|in|on|there|joined|muted|present|online|connected|all here|all set|all good|on the call|on the line)( now| yet| to start| to begin| to go)?",
        // English: does that make sense, any questions, can we start.
        "(does|do|did) (that|this|it|everything|all of that|all that) (make|makes) sense( to you| so far| to everyone| to everybody| to all)?",
        "(does|do) (that|this|it) (sound|look|seem|feel) (ok|okay|good|fine|right|reasonable|clear|alright|all right)( to you| to everyone| so far)?",
        "(is|are) (that|this|everything|we) (clear|ok|okay|fine|good|alright|all right|understood|making sense|all clear|all good|good to go|set)( so far| to everyone| to you| for you| now| with you)?",
        "(any|are there any|do you have any|does anyone have any|anyone have any|do you guys have any|got any|have you got any|is there any) (more |other |further |additional )?(questions|comments|concerns|thoughts|doubts|feedback|issues)( so far| on that| about that| about this| from anyone| from your side| for me| from you| from you guys| at this point| before we go| before we move on| before we continue)?",
        "(is|was) there anything (else|more)( to add| you want to add| you would like to add)?",
        "(anything|something) (else|more|to add)( to add| from you| from your side| on that| before we go)?",
        "(anyone|does anyone|would anyone|would you|would you like to) (want|like|wish|have anything) to (add|say|share|comment|ask|raise|mention|discuss)( anything| something| else)?",
        "(shall|should|can|may|could|will|are) (we|i|you) (start|begin|get started|kick off|continue|proceed|move on|go ahead|get going|jump in|dive in|wrap up|get into it|go on|go|carry on|begin now|start now|start the meeting|start the call|share my screen|share the screen|present|share|stop sharing|go through it|take it from here)( now| then| again| if you are ready| if everyone is ready| if that is ok| if thats ok| if you do not mind| if you dont mind| ok| okay)?",
        "(are|is) (we|you|everyone|everybody) (ready|good|set|all set)( to (start|begin|go|continue|proceed|move on|get started))?",
        "(are you with me|you with me|are we good|are we all good|we good|you good|you got it|got it|get it|you know what i mean|know what i mean|see what i mean|you see|isnt that right|isnt that so|isnt that true|isnt that the case|wouldnt you say|wouldnt you agree|dont you think|is that right|is that so|is that true)",
        // English: rhetorical.
        "(who knew|who would have thought|who would have guessed|who would have known|who couldve known)",
        "what (can|could) (i|you|we) (say|do)",
        "what (are|were) the odds",
        "(can|could) you (believe|imagine) (it|that|this)",
        "(isnt|is not) that something",
        "how about that",
        "(can|could) you imagine( that)?",
        "(guess|you know) what( happened)?"
    ]

    private static let socialPattern: NSRegularExpression = {
        let source = "^(?:" + socialPhrases.map { "(?:\($0))" }.joined(separator: "|") + ")$"
        // The patterns are constants in this file: a typo is a programmer's error, found by the tests.
        return (try? NSRegularExpression(pattern: source)) ?? NSRegularExpression()
    }()

    // MARK: Tags

    /// Closing words that turn a statement into a request for agreement ("..., né?", "..., right?"),
    /// and are said without a comma only when there is no other way to read them.
    private static let plainTags: [[String]] = [
        ["ne"], ["nao", "e"], ["nao", "e", "mesmo"], ["nao", "e", "verdade"], ["ne", "nao"], ["ne", "mesmo"], ["ne", "verdade"],
        ["isnt", "it"], ["isnt", "that", "right"], ["isnt", "that", "so"], ["isnt", "that", "true"], ["arent", "you"], ["arent", "they"],
        ["arent", "we"], ["doesnt", "it"], ["dont", "you"], ["dont", "we"], ["dont", "they"], ["wont", "it"], ["wasnt", "it"],
        ["werent", "they"], ["wouldnt", "you", "say"], ["wouldnt", "you", "agree"], ["you", "know"], ["innit"], ["hein"]
    ]

    /// Tags that are also ordinary words ("Which one is right?", "Quem está certo?"), so they only
    /// count when a comma sets them apart.
    private static let commaTags: [[String]] = [
        ["right"], ["ok"], ["okay"], ["certo"], ["ta"], ["ta", "bom"], ["ta", "certo"], ["correto"], ["correct"], ["entendeu"],
        ["entenderam"], ["sabe"], ["viu"], ["yeah"], ["yes"], ["huh"], ["eh"], ["alright"], ["all", "right"], ["sure"],
        ["combinado"], ["beleza"], ["blz"], ["tranquilo"], ["fechado"], ["fechou"], ["agreed"], ["deal"], ["good"], ["fine"],
        ["clear"], ["got", "it"], ["understood"], ["ok", "with", "you"], ["faz", "sentido"], ["make", "sense"], ["makes", "sense"],
        ["fair", "enough"], ["tudo", "bem"], ["tudo", "certo"], ["concorda"], ["concordam"], ["exato"], ["isso"], ["nao"], ["no"]
    ]

    /// Whether the sentence ends by asking for agreement to what it just said. It needs something
    /// before the tag: a sentence that is only the tag is a short question of its own.
    private static func endsWithTag(_ core: [String], original: String) -> Bool {
        func matches(_ tag: [String]) -> Bool {
            core.count >= tag.count + 2 && Array(core.suffix(tag.count)) == tag
        }
        if plainTags.contains(where: matches) { return true }
        guard let tag = commaTags.filter(matches).max(by: { $0.count < $1.count }) else { return false }
        return isSetApartByComma(lastWords: tag.count, of: original)
    }

    /// Whether the last `count` words of `text` (which ends with its question mark) come right after
    /// a comma, as in "It ships on Friday, right?".
    private static func isSetApartByComma(lastWords count: Int, of text: String) -> Bool {
        func isWordCharacter(_ character: Character) -> Bool {
            character.isLetter || character.isNumber || character == "'" || character == "\u{2019}"
        }
        let body = Array(text.dropLast())
        var index = body.count - 1
        for _ in 0..<count {
            while index >= 0, !isWordCharacter(body[index]) { index -= 1 }
            guard index >= 0 else { return false }
            while index >= 0, isWordCharacter(body[index]) { index -= 1 }
        }
        while index >= 0, body[index].isWhitespace { index -= 1 }
        return index >= 0 && body[index] == ","
    }

    // MARK: Names and quotes

    /// What is said inside the quotation marks the sentence ends with ("She asked “can you hear
    /// me?”"): that is the question, and what comes before it only reports it.
    static func quotedPart(of text: String) -> String {
        guard let opening = text.lastIndex(where: { "\"\u{201C}\u{00AB}".contains($0) }) else { return text }
        let quoted = String(text[text.index(after: opening)...])
        return quoted.split(whereSeparator: \.isWhitespace).count >= minimumWords ? quoted : text
    }

    /// `text` without the one or two words it opens with when each is set apart by a comma, as a
    /// name or an interjection is ("Rafael, can you hear me?", "Sim, Ana, qual é o prazo?"). We do
    /// not know the names in a call, and none of them is what the sentence asks. Nothing is dropped
    /// when too little would be left.
    static func strippingLeadingNames(from text: String) -> String {
        var rest = Substring(text)
        for _ in 0..<2 {
            guard let comma = rest.firstIndex(of: ","), rest[..<comma].split(whereSeparator: \.isWhitespace).count == 1 else { break }
            let after = rest[rest.index(after: comma)...].drop(while: \.isWhitespace)
            guard after.split(whereSeparator: \.isWhitespace).count >= minimumWords else { break }
            rest = after
        }
        return String(rest)
    }
}
