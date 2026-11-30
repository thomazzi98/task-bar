import Foundation
import Testing
@testable import TaskBarCore

@Suite("Refinement queue")
struct RefinementQueueTests {
    @Test func requestsGoOutOldestFirst() {
        var queue = RefinementQueue<String>()
        queue.push("a", at: 0)
        queue.push("b", at: 1)
        queue.push("c", at: 2)
        #expect(queue.pop(at: 3).next == "a")
        #expect(queue.pop(at: 3).next == "b")
        #expect(queue.pop(at: 3).next == "c")
        #expect(queue.pop(at: 3).next == nil)
        #expect(queue.isEmpty)
    }

    @Test func aRequestThatWaitedTooLongIsGivenUpAndTheNewerOnesGoOn() {
        var queue = RefinementQueue<String>(maximumAge: 10)
        queue.push("old", at: 0)
        queue.push("older still", at: -3)
        queue.push("fresh", at: 9)
        let result = queue.pop(at: 12)
        #expect(result.next == "fresh")
        #expect(Set(result.dropped) == ["old", "older still"])
    }

    @Test func aRequestAtTheLimitIsStillSent() {
        var queue = RefinementQueue<String>(maximumAge: 10)
        queue.push("a", at: 0)
        #expect(queue.pop(at: 10).next == "a")
    }

    @Test func aQueueOlderThanTheLimitSendsNothing() {
        var queue = RefinementQueue<String>(maximumAge: 10)
        queue.push("a", at: 0)
        queue.push("b", at: 1)
        let result = queue.pop(at: 30)
        #expect(result.next == nil)
        #expect(result.dropped == ["a", "b"])
    }

    @Test func aFullQueueGivesUpTheOldest() {
        var queue = RefinementQueue<Int>(capacity: 3)
        #expect(queue.push(1, at: 0).isEmpty)
        queue.push(2, at: 0)
        queue.push(3, at: 0)
        #expect(queue.push(4, at: 0) == [1])
        #expect(queue.count == 3)
        #expect(queue.pop(at: 0).next == 2)
    }

    @Test func dictationGoesFirstAndIsNeverGivenUpForAge() {
        var queue = RefinementQueue<String>(maximumAge: 10)
        queue.push("meeting", at: 0)
        queue.push("dictated", priority: .dictation, at: 0)
        let result = queue.pop(at: 60)
        #expect(result.next == "dictated")
        #expect(result.dropped == ["meeting"])
    }

    @Test func dictationDoesNotCountAgainstTheMeetingsCapacity() {
        var queue = RefinementQueue<String>(capacity: 1)
        queue.push("dictated", priority: .dictation, at: 0)
        #expect(queue.push("meeting", at: 0).isEmpty)
        #expect(queue.count == 2)
    }

    @Test func endingAMeetingEmptiesTheQueue() {
        var queue = RefinementQueue<String>()
        queue.push("a", at: 0)
        queue.push("b", at: 0)
        #expect(queue.removeAll() == ["a", "b"])
        #expect(queue.isEmpty)
    }
}

@Suite("Whisper prompt")
struct WhisperPromptTests {
    @Test func theGlossaryComesFirstThenTheBuiltInTermsForPortuguese() throws {
        let prompt = try #require(WhisperPrompt.make(glossary: "Skyone\nGuardian", language: .portugueseBrazil))
        #expect(prompt.hasPrefix("Skyone, Guardian, deploy"))
        #expect(prompt.contains("Kubernetes"))
    }

    @Test func anEnglishMeetingGetsOnlyTheGlossary() throws {
        let prompt = try #require(WhisperPrompt.make(glossary: "Skyone, Guardian", language: .englishUS))
        #expect(prompt == "Skyone, Guardian")
        #expect(WhisperPrompt.make(glossary: "", language: .englishUS) == nil)
    }

    @Test func aPortugueseMeetingWithoutAGlossaryStillGetsTheBuiltInTerms() throws {
        let prompt = try #require(WhisperPrompt.make(glossary: "", language: .portugueseBrazil))
        #expect(prompt.hasPrefix("deploy, rollback"))
    }

    @Test func aTermTheGlossaryAlreadyHasIsNotRepeated() throws {
        let prompt = try #require(WhisperPrompt.make(glossary: "Kubernetes\nDEPLOY", language: .portugueseBrazil))
        let words = prompt.components(separatedBy: ", ")
        #expect(words.filter { $0.lowercased() == "kubernetes" }.count == 1)
        #expect(words.filter { $0.lowercased() == "deploy" }.count == 1)
    }

    @Test func theExplanationOfATermIsLeftOut() {
        let terms = WhisperPrompt.glossaryTerms(in: """
        SLA - service level agreement
        RTO: tempo de recuperação
        - Guardian (o produto novo)
        PCI = padrão de cartões
        * Skyone — a empresa
        """)
        #expect(terms == ["SLA", "RTO", "Guardian", "PCI", "Skyone"])
    }

    @Test func commasAndSemicolonsSeparateTerms() {
        #expect(WhisperPrompt.glossaryTerms(in: "Pix, Boleto; Open Finance") == ["Pix", "Boleto", "Open Finance"])
    }

    @Test func aSentenceIsNotATerm() {
        let long = "Esta é uma frase longa demais para ser um termo de glossário de verdade"
        #expect(WhisperPrompt.glossaryTerms(in: long).isEmpty)
    }

    @Test func thePromptIsCutByWholeTermsToItsLimit() throws {
        let glossary = (0..<200).map { "termo-numero-\($0)" }.joined(separator: "\n")
        let prompt = try #require(WhisperPrompt.make(glossary: glossary, language: .portugueseBrazil))
        #expect(prompt.count <= WhisperPrompt.maximumCharacters)
        // Cut at a term, not in the middle of one.
        #expect(!prompt.hasSuffix(","))
        #expect(prompt.components(separatedBy: ", ").allSatisfy { $0.hasPrefix("termo-numero-") })
    }

    @Test func theAssistantAndWhisperShareTheSameBuiltInTerms() {
        let system = MeetingPrompt.systemPrompt(spokenLanguage: "Brazilian Portuguese", answerLanguage: "English")
        #expect(system.contains(MeetingPrompt.termsToExpect.joined(separator: ", ")))
        #expect(MeetingPrompt.termsToExpect.count == 40)
    }
}
