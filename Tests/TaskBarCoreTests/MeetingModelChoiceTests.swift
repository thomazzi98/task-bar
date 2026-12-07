import Foundation
import Testing
@testable import TaskBarCore

@Suite("Meeting model choice")
struct MeetingModelChoiceTests {
    private func choice(_ text: String) throws -> MeetingModelChoice {
        try #require(MeetingModelChoice.parse(text))
    }

    // MARK: Catalogue

    @Test func theCatalogueListsTheModelsOfTheSupportedGenerationsByTheirExactIDs() {
        let ids = MeetingModelCatalogue.families.map { $0.options.map(\.id) }
        #expect(ids == [
            ["claude-fable-5-2", "claude-fable-5-1", "claude-fable-5"],
            ["claude-opus-5-5", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6"],
            ["claude-sonnet-5-5", "claude-sonnet-5", "claude-sonnet-4-6"],
            ["claude-haiku-5-5"]
        ])
        #expect(MeetingModelCatalogue.families.map(\.title) == ["Fable", "Opus", "Sonnet", "Haiku"])
        #expect(MeetingModelCatalogue.latest.options.map(\.id) == ["opus", "sonnet", "haiku"])
    }

    @Test func everyCatalogueIDPassesTheValidationRuleAndNoneCarriesADate() {
        for option in MeetingModelCatalogue.all {
            #expect(MeetingModelChoice.isValidName(option.id), "\(option.id)")
            #expect(MeetingModelChoice.parse(option.id) != nil)
            #expect(!option.id.contains("20"), "\(option.id) looks like it has a date suffix")
        }
        #expect(Set(MeetingModelCatalogue.all.map(\.id)).count == MeetingModelCatalogue.all.count)
    }

    @Test func titlesAndShortLabelsFollowTheNamesTheOwnerGave() throws {
        let sonnet = try choice("claude-sonnet-5-5")
        #expect(sonnet.title == "Claude Sonnet 5.5")
        #expect(sonnet.shortLabel == "Sonnet 5.5")
        let fable = try choice("claude-fable-5-2")
        #expect(fable.title == "Claude Fable 5.2")
        #expect(fable.shortLabel == "Fable 5.2")
        #expect(try choice("claude-opus-5").shortLabel == "Opus 5")
        #expect(try choice("opus").title == "Opus (latest)")
        #expect(try choice("haiku").shortLabel == "Haiku")
    }

    @Test func aFreshInstallAnswersLiveWithHaikuAndSummarisesWithSonnet() {
        #expect(MeetingModelChoice.liveDefault.storedValue == "claude-haiku-5-5")
        #expect(MeetingModelChoice.liveDefault.option?.id == "claude-haiku-5-5")
        #expect(MeetingModelChoice.summaryDefault.storedValue == "claude-sonnet-5-5")
        #expect(MeetingModelChoice.summaryDefault.option?.id == "claude-sonnet-5-5")
    }

    // MARK: Defaults in Settings

    @Test func withNothingStoredTheTwoRowsTakeTheirOwnDefaults() {
        let defaults = MeetingModelDefaults.resolve(legacy: nil, live: nil, summary: nil)
        #expect(defaults.live == .liveDefault)
        #expect(defaults.summary == .summaryDefault)
    }

    @Test func theSingleDefaultOfEarlierVersionsBecomesTheSummaryRow() throws {
        let defaults = MeetingModelDefaults.resolve(legacy: "claude-opus-5-5", live: nil, summary: nil)
        #expect(defaults.summary.storedValue == "claude-opus-5-5")
        #expect(defaults.live == .liveDefault)

        // What older versions wrote for an alias or for Claude Code's own choice is kept as it was.
        #expect(MeetingModelDefaults.resolve(legacy: "sonnet", live: nil, summary: nil).summary.storedValue == "sonnet")
        #expect(MeetingModelDefaults.resolve(legacy: "default", live: nil, summary: nil).summary == .claudeCodeDefault)
    }

    @Test func aRowThatWasStoredWinsOverTheEarlierSingleDefault() {
        let defaults = MeetingModelDefaults.resolve(legacy: "claude-opus-5-5", live: "claude-sonnet-5", summary: "claude-fable-5-2")
        #expect(defaults.live.storedValue == "claude-sonnet-5")
        #expect(defaults.summary.storedValue == "claude-fable-5-2")
    }

    @Test func anUnreadableStoredValueReadsAsClaudeCodesDefaultLikeEverywhereElse() {
        let defaults = MeetingModelDefaults.resolve(legacy: nil, live: "--bad", summary: "")
        #expect(defaults.live == .claudeCodeDefault)
        #expect(defaults.summary == .claudeCodeDefault)
    }

    // MARK: Validation

    @Test func aTypedNameIsTrimmedAndKept() throws {
        let typed = try choice("  claude-opus-4-5-20251101 \n")
        #expect(typed.modelArgument == "claude-opus-4-5-20251101")
        #expect(typed.storedValue == "claude-opus-4-5-20251101")
        #expect(typed.isCustom)
        #expect(typed.title == "claude-opus-4-5-20251101")
    }

    @Test func everyCharacterThatCanAppearInAModelIDIsAccepted() {
        for name in [
            "claude-sonnet-4-5", "my_model.v2", "anthropic.claude-3-5-sonnet-20241022-v2:0", "claude-opus-5-5[1m]",
            "us.anthropic/claude@2", "arn:aws:bedrock:us-east-1:123456789012:inference-profile/us.anthropic.claude-sonnet-4-5-v1:0"
        ] {
            #expect(MeetingModelChoice.isValidName(name), "\(name)")
        }
    }

    @Test func emptyTextAndTextWithOtherCharactersIsRefused() {
        for text in ["", "   ", "two words", "semi;colon", "quote\"s", "tab\there", "new\nline", "$(whoami)", "model`x`", "naïve", "模型", "a=b", "a,b", "-leading-dash", "--flag"] {
            #expect(MeetingModelChoice.parse(text) == nil, "\(text.debugDescription)")
        }
    }

    @Test func aNameIsLimitedInLength() {
        #expect(MeetingModelChoice.isValidName(String(repeating: "a", count: MeetingModelChoice.maximumNameLength)))
        #expect(!MeetingModelChoice.isValidName(String(repeating: "a", count: MeetingModelChoice.maximumNameLength + 1)))
    }

    @Test func theWordDefaultMeansClaudeCodesOwnChoice() throws {
        #expect(try choice("default") == .claudeCodeDefault)
        #expect(try choice("  Default ") == .claudeCodeDefault)
        #expect(MeetingModelChoice.claudeCodeDefault.modelArgument == nil)
        #expect(MeetingModelChoice.claudeCodeDefault.isClaudeCodeDefault)
        #expect(MeetingModelChoice.claudeCodeDefault.title == "Claude Code default")
        #expect(MeetingModelChoice.claudeCodeDefault.shortLabel == "Default")
        #expect(MeetingModelChoice.claudeCodeDefault.storedValue == "default")
    }

    @Test func aStoredValueThatCannotBeReadFallsBackToClaudeCodesDefault() {
        #expect(MeetingModelChoice(storedValue: "") == .claudeCodeDefault)
        #expect(MeetingModelChoice(storedValue: "not a model!") == .claudeCodeDefault)
        #expect(MeetingModelChoice(storedValue: String(repeating: "x", count: 500)) == .claudeCodeDefault)
        #expect(MeetingModelChoice(storedValue: "claude-opus-5-5") == MeetingModelChoice(MeetingModelCatalogue.opus.options[0]))
    }

    // MARK: Storage

    @Test func theAliasesTheAppStoredBeforeStillDecodeAndPassThroughUnchanged() throws {
        for alias in ["haiku", "sonnet", "opus"] {
            let stored = try choice(alias)
            #expect(stored.modelArgument == alias)
            #expect(stored.storedValue == alias)
            #expect(!stored.isCustom)
            let decoded = try JSONDecoder().decode(MeetingModelChoice.self, from: Data("\"\(alias)\"".utf8))
            #expect(decoded == stored)
        }
        #expect(try choice("sonnet").title == "Sonnet (latest)")
    }

    @Test func aChoiceEncodesAsOneString() throws {
        let data = try JSONEncoder().encode([MeetingModelChoice.summaryDefault, .claudeCodeDefault, try choice("my-model")])
        #expect(String(decoding: data, as: UTF8.self) == #"["claude-sonnet-5-5","default","my-model"]"#)
        #expect(try JSONDecoder().decode([MeetingModelChoice].self, from: data) == [.summaryDefault, .claudeCodeDefault, try choice("my-model")])
    }

    @Test func aDocumentWithAnUnreadableChoiceStillDecodes() throws {
        struct Holder: Decodable { var model: MeetingModelChoice }
        #expect(try JSONDecoder().decode(Holder.self, from: Data(#"{"model":"bad name"}"#.utf8)).model == .claudeCodeDefault)
        #expect(try JSONDecoder().decode(Holder.self, from: Data(#"{"model":42}"#.utf8)).model == .claudeCodeDefault)
    }

    // MARK: Labels

    @Test func aReportedModelNameReadsAsFamilyAndVersion() {
        #expect(MeetingModelChoice.label(forModelName: "claude-haiku-4-5-20251001") == "Haiku 4.5")
        #expect(MeetingModelChoice.label(forModelName: "claude-opus-5-5") == "Opus 5.5")
        #expect(MeetingModelChoice.label(forModelName: "claude-sonnet-5") == "Sonnet 5")
        #expect(MeetingModelChoice.label(forModelName: "claude-opus-5-5[1m]") == "Opus 5.5 [1m]")
    }

    @Test func aNameOfAnotherShapeLosesItsPrefixAndIsCutShort() {
        #expect(MeetingModelChoice.label(forModelName: "claude-3-5-sonnet-20241022") == "3-5-sonnet-20241022")
        #expect(MeetingModelChoice.label(forModelName: "my-model") == "my-model")
        let long = "anthropic.claude-3-5-sonnet-20241022-v2:0"
        let label = MeetingModelChoice.label(forModelName: long)
        #expect(label.count == 22)
        #expect(label.hasSuffix("…"))
    }

    @Test func aTypedNameUsesTheSameShortLabel() throws {
        #expect(try choice("claude-haiku-4-5-20251001").shortLabel == "Haiku 4.5")
        #expect(try choice("my-model").shortLabel == "my-model")
    }

    @Test func choicesAreComparedByTheirModel() throws {
        #expect(try choice("claude-opus-5-5") == MeetingModelChoice(MeetingModelCatalogue.opus.options[0]))
        #expect(try choice("opus") != choice("claude-opus-5-5"))
        #expect(MeetingModelChoice.claudeCodeDefault != .summaryDefault)
    }
}
