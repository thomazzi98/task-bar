import Foundation
import Testing
@testable import TaskBarCore

@Suite("Preset files")
struct MeetingPresetFilesTests {
    private func makeFile(_ name: String, in temp: TemporaryDirectory, text: String = "price list") throws -> URL {
        let url = temp.url.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func supportDirectory(in temp: TemporaryDirectory) -> URL {
        temp.url.appendingPathComponent("support", isDirectory: true)
    }

    @Test func aFileIsCopiedUnderThePresetsFolder() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let support = supportDirectory(in: temp)
        let preset = UUID()
        let stored = try MeetingPresetFiles.store(
            try makeFile("Acme pricing.pdf", in: temp), presetID: preset, supportDirectory: support
        )

        #expect(stored.name == "Acme pricing.pdf")
        #expect(stored.storedPath == "Meeting Presets/\(preset.uuidString)/Acme pricing.pdf")
        #expect(try String(contentsOf: support.appendingPathComponent(stored.storedPath), encoding: .utf8) == "price list")
    }

    @Test func theCopyOutlivesTheOriginal() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let support = supportDirectory(in: temp)
        let original = try makeFile("brief.md", in: temp)
        let stored = try MeetingPresetFiles.store(original, presetID: UUID(), supportDirectory: support)
        try FileManager.default.removeItem(at: original)

        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent(stored.storedPath).path))
    }

    @Test func aNameAlreadyTakenGetsANumber() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let support = supportDirectory(in: temp)
        let preset = UUID()
        let file = try makeFile("brief.md", in: temp)
        _ = try MeetingPresetFiles.store(file, presetID: preset, supportDirectory: support)
        let second = try MeetingPresetFiles.store(file, presetID: preset, supportDirectory: support)

        #expect(second.name == "brief.md")
        #expect(second.storedPath.hasSuffix("/brief 2.md"))
    }

    @Test func aFileCanBeRemovedAndLeavesTheOthers() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let support = supportDirectory(in: temp)
        let preset = UUID()
        let first = try MeetingPresetFiles.store(try makeFile("a.md", in: temp), presetID: preset, supportDirectory: support)
        let second = try MeetingPresetFiles.store(try makeFile("b.md", in: temp), presetID: preset, supportDirectory: support)
        MeetingPresetFiles.remove(first, supportDirectory: support)

        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent(first.storedPath).path))
        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent(second.storedPath).path))
    }

    @Test func aPathOutsideThePresetsFolderIsNeverDeleted() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let support = supportDirectory(in: temp)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let precious = support.appendingPathComponent("tasks.json")
        try "[]".write(to: precious, atomically: true, encoding: .utf8)

        MeetingPresetFiles.remove(PresetFile(name: "tasks.json", storedPath: "tasks.json"), supportDirectory: support)
        MeetingPresetFiles.remove(PresetFile(name: "x", storedPath: "Meeting Presets/../tasks.json"), supportDirectory: support)

        #expect(FileManager.default.fileExists(atPath: precious.path))
    }

    @Test func deletingAPresetRemovesItsFolderAndNoOtherPresets() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let support = supportDirectory(in: temp)
        let doomed = UUID()
        let kept = UUID()
        _ = try MeetingPresetFiles.store(try makeFile("a.md", in: temp), presetID: doomed, supportDirectory: support)
        let survivor = try MeetingPresetFiles.store(try makeFile("b.md", in: temp), presetID: kept, supportDirectory: support)
        MeetingPresetFiles.removeAll(of: doomed, supportDirectory: support)

        #expect(!FileManager.default.fileExists(atPath: support.appendingPathComponent("Meeting Presets/\(doomed.uuidString)").path))
        #expect(FileManager.default.fileExists(atPath: support.appendingPathComponent(survivor.storedPath).path))
    }

    @Test func aFileThatCannotBeCopiedThrows() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let missing = temp.url.appendingPathComponent("nothing.md")
        #expect(throws: (any Error).self) {
            try MeetingPresetFiles.store(missing, presetID: UUID(), supportDirectory: temp.url)
        }
    }
}
