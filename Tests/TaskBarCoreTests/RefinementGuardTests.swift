import Foundation
import Testing
@testable import TaskBarCore

@Suite("Refinement guards")
struct RefinementGuardTests {
    private func judge(_ live: String, _ whisper: String, seconds: TimeInterval = 4) -> RefinementGuard.Verdict {
        RefinementGuard.judge(live: live, whisper: whisper, audioSeconds: seconds)
    }

    @Test func whisperTextThatFixesATermIsUsed() {
        let verdict = judge("vamos abrir um pulo recu este hoje", "Vamos abrir um pull request hoje.")
        #expect(verdict == .use("Vamos abrir um pull request hoje."))
    }

    @Test func nothingFromWhisperKeepsTheLiveText() {
        #expect(judge("bom dia", "") == .keepLive(.empty))
        #expect(judge("bom dia", "   \n ") == .keepLive(.empty))
    }

    @Test func soundTagsAreNotSpeech() {
        #expect(judge("bom dia", "[BLANK_AUDIO]") == .keepLive(.empty))
        #expect(judge("bom dia", "(música)") == .keepLive(.empty))
        #expect(judge("bom dia", "♪ ♪") == .keepLive(.empty))
        #expect(judge("bom dia", "[MÚSICA] ♪") == .keepLive(.empty))
        // A tag around speech is dropped and the speech stays.
        #expect(judge("bom dia a todos", "[BLANK_AUDIO] Bom dia a todos, tudo bem?") == .use("Bom dia a todos, tudo bem?"))
    }

    @Test func punctuationAloneIsNotSpeech() {
        #expect(judge("hm", ". . . .") == .keepLive(.punctuationOnly))
        #expect(judge("hm", "...") == .keepLive(.punctuationOnly))
        #expect(judge("hm", "- ?") == .keepLive(.punctuationOnly))
    }

    @Test func theSubtitlesWhisperWritesOverSilenceAreRefused() {
        for phrase in [
            "Legendas pela comunidade Amara.org",
            "Obrigado por assistir!",
            "Thanks for watching!",
            "Thank you for watching.",
            "Inscreva-se no canal",
            "Subtitles by the Amara.org community",
            "Tradução e legendas por Fulano"
        ] {
            #expect(judge("bom dia a todos", phrase) == .keepLive(.hallucination), "\(phrase)")
        }
    }

    @Test func aCreditInsideLongerTextIsStillRefused() {
        #expect(judge("então a gente combinou isso", "Então a gente combinou isso. Legendas pela comunidade Amara.org")
            == .keepLive(.hallucination))
    }

    @Test func aCreditLineThatTheLiveTextSaysTooIsWhatThePersonSaid() {
        // Both recognisers heard it: it is in the audio, not made up over silence.
        #expect(judge("o vídeo está legendado por um amigo nosso", "O vídeo está legendado por um amigo nosso.")
            == .keepLive(.sameWords))
        #expect(judge("please subscribe to my channel", "Please subscribe to my channel.") == .keepLive(.sameWords))
        // Only Whisper has it: refused, as before.
        #expect(judge("bom dia a todos", "Bom dia a todos. Subscribe to my channel.") == .keepLive(.hallucination))
    }

    @Test func subscribingToAQueueIsNotACreditLine() {
        // "subscribe to" used to be on the list, and a real line about messaging fell back to Apple.
        #expect(judge("we need to subscribe to the queue", "We need to subscribe to the queue.")
            == .keepLive(.sameWords))
        // Apple missed it and Whisper has it right: that is the improvement, not a hallucination.
        #expect(judge("precisamos de um sabscraibe na fila de mensagens", "Precisamos de um subscribe to the queue de mensagens.")
            == .use("Precisamos de um subscribe to the queue de mensagens."))
    }

    @Test func aStockPhraseIsTakenAsAWholeWordNotAsPartOfAnother() {
        #expect(RefinementGuard.isStockPhraseAlone("You.", live: "your plan is good"))
        #expect(!RefinementGuard.isStockPhraseAlone("You.", live: "so what do you think"))
    }

    @Test func aPieceThatIsOnlyAStockPhraseIsNotPartOfTheText() {
        #expect(RefinementGuard.isStockPhraseAlone("Obrigado.", live: "pode ser na quinta"))
        #expect(RefinementGuard.isStockPhraseAlone(" Thank you. ", live: "so what do you think"))
        #expect(RefinementGuard.isStockPhraseAlone("[BLANK_AUDIO] Tchau!", live: "bom dia"))
        // The live text said it too: it is speech.
        #expect(!RefinementGuard.isStockPhraseAlone("Obrigado.", live: "bom dia e obrigado"))
        // More than the stock phrase, or nothing to judge.
        #expect(!RefinementGuard.isStockPhraseAlone("Obrigado a todos.", live: "bom dia"))
        #expect(!RefinementGuard.isStockPhraseAlone("[BLANK_AUDIO]", live: "bom dia"))
        #expect(!RefinementGuard.isStockPhraseAlone("", live: "bom dia"))
    }

    @Test func aStockPhraseIsRefusedOnlyWhenTheLiveTextDoesNotSayIt() {
        #expect(judge("pode ser na quinta", "Obrigado.") == .keepLive(.hallucination))
        #expect(judge("so what do you think", "Thank you.") == .keepLive(.hallucination))
        // Both heard it: nothing to replace, and nothing wrong.
        #expect(judge("obrigado", "Obrigado.") == .keepLive(.sameWords))
    }

    @Test func aWordSaidOverAndOverIsALoop() {
        #expect(judge("sim sim", "Sim. Sim. Sim. Sim. Sim. Sim.") == .keepLive(.repetition))
        #expect(judge("a gente vai fazer", "a gente vai a a a a a a fazer") == .keepLive(.repetition))
    }

    @Test func aWordThatMostOfALongTextIsMadeOfIsALoop() {
        #expect(judge("yeah we can do that or not", "yeah yeah we yeah yeah yeah yeah can")
            == .keepLive(.repetition))
    }

    @Test func ordinaryRepetitionIsKept() {
        #expect(judge("muito muito bom", "Muito, muito bom.") == .keepLive(.sameWords))
        #expect(judge("não não não eu entendi", "Não, não, não, eu entendi!") == .keepLive(.sameWords))
    }

    @Test func textMuchShorterThanTheLiveTextIsRefused() {
        let live = "então a gente precisa revisar o plano de rollback antes de fazer o deploy na sexta"
        #expect(judge(live, "Então a gente precisa.") == .keepLive(.tooShort))
    }

    @Test func textMuchLongerThanTheLiveTextIsRefused() {
        let live = "vamos ver o deploy"
        let invented = "Vamos ver o deploy e depois conversar sobre todos os outros assuntos que ficaram pendentes na reunião passada"
        #expect(judge(live, invented, seconds: 12) == .keepLive(.tooLong))
    }

    @Test func shortTextsMayDifferByMoreThanHalfTheirLength() {
        // A few letters against a few more: the ratio is far off and nothing is wrong.
        #expect(judge("cash", "Cache.") == .use("Cache."))
        #expect(judge("ok", "Tudo bem, ok.") == .use("Tudo bem, ok."))
        #expect(judge("deploy", "Deploy.") == .keepLive(.sameWords))
    }

    @Test func aDifferenceOfMoreThanAFewLettersCountsEvenInShortText() {
        #expect(judge("ok obrigado pessoal", "Obrigado.") == .keepLive(.tooShort))
    }

    @Test func moreLettersThanAnyoneSpeaksInThatTimeIsRefused() {
        let live = "internacionalizacao desenvolvimento responsabilidade infraestrutura arquitetura documentacao"
        let changed = "Internacionalização desenvolvimento responsabilidade infraestrutura arquitetura documento"
        #expect(judge(live, changed, seconds: 2) == .keepLive(.tooLong))
        // The same text over the time it takes to say it is fine.
        #expect(judge(live, changed, seconds: 12) == .use(changed))
    }

    @Test func aRewriteThatOnlyChangesCaseAndPunctuationIsNotAReplacement() {
        #expect(judge("bom dia pessoal tudo bem", "Bom dia, pessoal. Tudo bem?") == .keepLive(.sameWords))
        #expect(judge("manda um e-mail", "Manda um email.") == .keepLive(.sameWords))
        #expect(judge("você", "Voce") == .keepLive(.sameWords))
    }

    @Test func aRealCorrectionIsUsedWhateverItsPunctuation() {
        #expect(judge("deixa no paô", "Deixa no payload.") == .use("Deixa no payload."))
        #expect(judge("rouba aqui", "Rollback.") == .use("Rollback."))
    }

    @Test func englishSpeechIsJudgedTheSameWay() {
        #expect(judge("lets merge the poll request", "Let's merge the pull request.") == .use("Let's merge the pull request."))
        #expect(judge("lets merge the pull request", "Thanks for watching!") == .keepLive(.hallucination))
    }

    @Test func theVerdictOffersItsReplacement() {
        #expect(RefinementGuard.Verdict.use("x").replacement == "x")
        #expect(RefinementGuard.Verdict.keepLive(.empty).replacement == nil)
    }
}

@Suite("Speech text")
struct SpeechTextTests {
    @Test func caseAccentsPunctuationAndSpacingAreNotADifference() {
        #expect(!SpeechText.differsMeaningfully("Olá, tudo bem?", "ola tudo bem"))
        #expect(!SpeechText.differsMeaningfully("pull request", "pull-request"))
        #expect(!SpeechText.differsMeaningfully("e-mail", "email"))
        #expect(!SpeechText.differsMeaningfully("OK.", "ok"))
    }

    @Test func anotherWordIsADifference() {
        #expect(SpeechText.differsMeaningfully("pulo recu este", "pull request"))
        #expect(SpeechText.differsMeaningfully("deploy na sexta", "deploy na quinta"))
        #expect(SpeechText.differsMeaningfully("um dois", "um dois três"))
    }

    @Test func aTermIsCountedWhereverItIsWrittenAsItsWords() {
        #expect(SpeechText.occurrences(of: "pull request", in: "Abre um Pull-Request e outro pull request.") == 2)
        #expect(SpeechText.occurrences(of: "webhook", in: "dois webhooks e um Webhook") == 2)
        #expect(SpeechText.occurrences(of: "Kubernetes", in: "no kubernets de novo") == 0)
        #expect(SpeechText.occurrences(of: "CI/CD", in: "o CI CD quebrou") == 1)
        #expect(SpeechText.occurrences(of: "deploy", in: "deployment e deploys") == 1)
    }

    @Test func aTermIsNotCountedInsideAnotherWord() {
        #expect(SpeechText.occurrences(of: "log", in: "o logger e o catalog") == 0)
        #expect(SpeechText.occurrences(of: "api", in: "uma api, a API") == 2)
        #expect(SpeechText.occurrences(of: "", in: "qualquer coisa") == 0)
        #expect(SpeechText.occurrences(of: "pull request", in: "pull") == 0)
    }

    @Test func nothingAgainstNothingIsNoDifference() {
        #expect(!SpeechText.differsMeaningfully("", "..."))
        #expect(SpeechText.differsMeaningfully("", "oi"))
    }
}
