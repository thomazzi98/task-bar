import Foundation
import Testing
@testable import TaskBarCore

@Suite("Meeting presets")
struct MeetingPresetTests {
    private func sample() -> MeetingPreset {
        MeetingPreset(
            name: "Client call",
            instructions: "I am the account manager. Flag any commitment on price.",
            glossary: "ARR: annual recurring revenue\nQBR: quarterly business review",
            userName: "Rafael",
            userRole: "Account manager",
            language: .portugueseBrazil,
            otherPartyName: "Acme",
            allowsWebSearch: true,
            files: [PresetFile(name: "pricing.md", storedPath: "presets/ABC/pricing.md")],
            createdAt: referenceDate,
            updatedAt: referenceDate.addingTimeInterval(60)
        )
    }

    @Test func presetsRoundTripThroughTheirFile() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = JSONFileStore<MeetingPresetsDocument>(url: temp.paths.meetingPresetsFile)
        let document = MeetingPresetsDocument(presets: [sample(), MeetingPreset(name: "Second", createdAt: referenceDate)])

        try store.save(document)
        #expect(try store.load() == document)
    }

    @Test func aNewPresetDoesNotAllowWebSearch() {
        #expect(MeetingPreset().allowsWebSearch == false)
        #expect(MeetingPreset().language == nil)
    }

    @Test func missingKeysTakeDefaults() throws {
        let json = #"{"presets":[{"name":"Bare"}]}"#
        let document = try JSONFileStore<MeetingPresetsDocument>.makeDecoder().decode(MeetingPresetsDocument.self, from: Data(json.utf8))
        let preset = try #require(document.presets.first)
        #expect(preset.name == "Bare")
        #expect(preset.instructions == "")
        #expect(preset.glossary == "")
        #expect(preset.language == nil)
        #expect(preset.otherPartyName == nil)
        #expect(preset.allowsWebSearch == false)
        #expect(preset.files.isEmpty)
        #expect(document.schemaVersion == MeetingPresetsDocument.currentSchemaVersion)
    }

    @Test func anUnknownLanguageOrAWrongTypeIsIgnored() throws {
        let json = #"{"presets":[{"name":"X","language":"tlh-KLINGON","allowsWebSearch":"sure","files":7,"instructions":false}]}"#
        let document = try JSONFileStore<MeetingPresetsDocument>.makeDecoder().decode(MeetingPresetsDocument.self, from: Data(json.utf8))
        let preset = try #require(document.presets.first)
        #expect(preset.language == nil)
        #expect(preset.allowsWebSearch == false)
        #expect(preset.files.isEmpty)
        #expect(preset.instructions == "")
    }

    @Test func aMissingListLoadsAsEmpty() throws {
        let document = try JSONFileStore<MeetingPresetsDocument>.makeDecoder().decode(MeetingPresetsDocument.self, from: Data("{}".utf8))
        #expect(document.presets.isEmpty)
    }

    @Test func anUnreadableListIsQuarantinedRatherThanLoadedAsEmpty() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = temp.paths.meetingPresetsFile
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"presets":"not a list"}"#.utf8).write(to: url)

        let outcome = JSONFileStore<MeetingPresetsDocument>(url: url).loadOrRecover(default: MeetingPresetsDocument())
        #expect(outcome.document.presets.isEmpty)
        #expect(outcome.quarantinedFile != nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func theContextHasBothSectionsWhenBothHaveText() {
        let text = sample().contextMarkdown()
        #expect(text == """
        # Instructions

        I am the account manager. Flag any commitment on price.

        # Glossary

        ARR: annual recurring revenue
        QBR: quarterly business review

        """)
    }

    @Test func theContextLeavesOutEmptySections() {
        #expect(MeetingPreset(instructions: "Only this.").contextMarkdown() == "# Instructions\n\nOnly this.\n")
        #expect(MeetingPreset(glossary: "Only terms.").contextMarkdown() == "# Glossary\n\nOnly terms.\n")
        #expect(MeetingPreset(instructions: "  \n ", glossary: "").contextMarkdown() == "")
        #expect(MeetingPreset().contextMarkdown() == "")
    }

    @Test func theContextTrimsSurroundingBlankLines() {
        let text = MeetingPreset(instructions: "\n\n  Be brief.  \n\n").contextMarkdown()
        #expect(text == "# Instructions\n\nBe brief.\n")
    }
}
