import Foundation
import Testing
@testable import TaskBarCore

@Suite("Which questions are worth answering without being asked")
struct AutoAnswerCueTests {
    private static let realQuestionsPortuguese = [
        "Qual é o prazo de entrega do novo endpoint?",
        "Você consegue explicar como funciona o rollback?",
        "E se o cliente tentar de novo depois de um dia?",
        "Quantos pods a gente precisa em produção?",
        "Esse endpoint já tem rate limit?",
        "Por que o pipeline falhou no staging?",
        "Dá pra fazer o deploy até sexta?",
        "Então, qual foi a causa raiz do incidente?",
        "A gente vai migrar o banco antes do release ou depois?",
        "Rafael, você pode me explicar o que mudou no contrato?",
        "Tudo bem se a gente mover o deploy pra segunda?",
        "Quem é o responsável por esse alerta?",
        "O que você acha de a gente usar feature flag nesse caso?",
        "Você pode compartilhar os números do último trimestre?",
        "Como a gente garante que o webhook não processa duas vezes?"
    ]

    private static let realQuestionsEnglish = [
        "What is the rollback plan if the migration fails?",
        "Can you walk me through the payment flow?",
        "How long does the deployment usually take?",
        "Why did the pipeline fail in staging?",
        "Who owns the webhook that retries the payments?",
        "Could you share the numbers for last quarter?",
        "So what would you do about the rate limit on the payments endpoint?",
        "Can you hear the difference between the two builds?",
        "Are you able to ship it before Friday?",
        "Do you see a problem with moving the release to Monday?",
        "Can you see the dashboard I just shared?",
        "Is the staging environment ready for the demo?",
        "Are we ready to ship the hotfix on Friday?",
        "Which one is right for the customer?",
        "What do you think about the new pricing plan?"
    ]

    private static let socialPortuguese = [
        "Tudo bem com você?",
        "E aí, tudo bem com vocês?",
        "Você está me ouvindo bem?",
        "Você consegue me ouvir?",
        "Vocês estão vendo minha tela?",
        "Dá para ver a minha tela?",
        "Podemos começar agora?",
        "Alguma dúvida até aqui?",
        "Isso é muito importante, né?",
        "O prazo é sexta, certo?",
        "Faz sentido para vocês?",
        "Quem diria, né?",
        "Como foi o fim de semana?",
        "Você acredita nisso?",
        "Todo mundo aqui já entrou?",
        "Esse é o plano final, tá bom?",
        "Como você está hoje?",
        "O que eu posso dizer?"
    ]

    private static let socialEnglish = [
        "Can you hear me?",
        "Can everyone see my screen?",
        "How are you doing today?",
        "Does that make sense?",
        "Any questions so far?",
        "Are you still there?",
        "Shall we get started?",
        "That's the final price, right?",
        "It's a great plan, isn't it?",
        "Can you believe that?",
        "What are the odds?",
        "Is everyone here?",
        "Is that clear?",
        "Am I audible?",
        "You know what I mean?",
        "So, are we ready to begin?",
        "Is my screen showing?",
        "How's it going, everyone?"
    ]

    @Test(arguments: realQuestionsPortuguese + realQuestionsEnglish)
    func aRealQuestionIsWorthAnswering(_ text: String) {
        #expect(QuestionCue.isQuestion(text))
        #expect(AutoAnswerCue.question(in: text) != nil, "\(text)")
    }

    @Test(arguments: socialPortuguese + socialEnglish)
    func aGreetingACheckOrATagIsNot(_ text: String) {
        // The panel still marks every one of them: only the automatic trigger is stricter.
        #expect(QuestionCue.isQuestion(text))
        #expect(AutoAnswerCue.question(in: text) == nil, "\(text)")
    }

    @Test func textThatIsNotAQuestionIsNeverOne() {
        #expect(AutoAnswerCue.question(in: "I wonder what happens next.") == nil)
        #expect(AutoAnswerCue.question(in: "Is it ready? Yes it is.") == nil)
        #expect(AutoAnswerCue.question(in: "") == nil)
        #expect(AutoAnswerCue.question(in: "What happens next") == nil)
    }

    @Test func twoWordQuestionsAreTooShort() {
        #expect(AutoAnswerCue.question(in: "Why not?") == nil)
        #expect(AutoAnswerCue.question(in: "Quanto custa?") == nil)
    }

    @Test func theQuestionIsTheSentenceThatAsks() {
        let text = "We went through the whole rollout plan again and the staging results looked fine. What would you do about the rate limit on the payments endpoint?"
        #expect(AutoAnswerCue.question(in: text) == "What would you do about the rate limit on the payments endpoint?")
    }

    @Test func aPleasantryAfterTheRealQuestionDoesNotHideIt() {
        #expect(AutoAnswerCue.question(in: "Qual é o prazo da entrega? Faz sentido?") == "Qual é o prazo da entrega?")
        #expect(AutoAnswerCue.question(in: "What is the deadline for the delivery? Does that make sense?") == "What is the deadline for the delivery?")
    }

    @Test func aGreetingBeforeTheRealQuestionDoesNotHideItEither() {
        #expect(AutoAnswerCue.question(in: "Can you hear me? What is the status of the migration?") == "What is the status of the migration?")
        #expect(AutoAnswerCue.question(in: "Tudo bem com vocês? Qual é o status da migração?") == "Qual é o status da migração?")
    }

    @Test func aGreetingAloneIsNotWorthAnAnswer() {
        #expect(AutoAnswerCue.question(in: "Okay. Can you hear me?") == nil)
        #expect(AutoAnswerCue.question(in: "Bom dia, pessoal. Vocês estão me ouvindo?") == nil)
    }

    @Test func aSocialPhraseInsideARealQuestionIsKept() {
        #expect(AutoAnswerCue.question(in: "Can you hear me say the version number twice?") != nil)
        #expect(AutoAnswerCue.question(in: "Does that make sense for the migration plan we discussed?") != nil)
        #expect(AutoAnswerCue.question(in: "Alguma dúvida sobre o contrato de integração com o banco?") != nil)
    }

    @Test func aWordThatCanBeATagIsOneOnlyAfterAComma() {
        #expect(AutoAnswerCue.question(in: "Quem está certo nesse caso?") != nil)
        #expect(AutoAnswerCue.question(in: "Which one of these two is right?") != nil)
        #expect(AutoAnswerCue.question(in: "The release goes out on Friday, right?") == nil)
        #expect(AutoAnswerCue.question(in: "A gente entrega na sexta, certo?") == nil)
    }

    @Test func aNameOrAFillerInFrontIsSetAside() {
        #expect(AutoAnswerCue.question(in: "Rafael, can you hear me?") == nil)
        #expect(AutoAnswerCue.question(in: "Ok, so, can you hear me?") == nil)
        #expect(AutoAnswerCue.question(in: "Ana, qual é o prazo da entrega?") != nil)
        #expect(AutoAnswerCue.question(in: "So, what is the plan for the migration?") != nil)
    }

    @Test func quotesAroundTheQuestionDoNotMatter() {
        #expect(AutoAnswerCue.question(in: "She asked \u{201C}what is the deadline for the delivery?\u{201D}") != nil)
        #expect(AutoAnswerCue.question(in: "She asked \u{201C}can you hear me?\u{201D}") == nil)
    }

    @Test func sentencesAreSplitAtTheirMarksAndNotInsideNumbers() {
        let parts = AutoAnswerCue.sentences(in: "It costs 3.5 dollars. Is that fine for you? Great!")
        #expect(parts == ["It costs 3.5 dollars.", "Is that fine for you?", "Great!"])
    }
}
