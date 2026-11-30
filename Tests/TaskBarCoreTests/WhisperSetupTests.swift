import Foundation
import Testing
@testable import TaskBarCore

@Suite("Whisper setup")
struct WhisperSetupTests {
    /// A file in `directory`, executable when asked.
    private func makeFile(_ name: String, in directory: URL, executable: Bool) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: url.path)
        return url
    }

    @Test func theOverrideBeatsTheSettingAndTheSettingBeatsTheUsualPlaces() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let override = try makeFile("override-server", in: temp.url, executable: true)
        let custom = try makeFile("custom-server", in: temp.url, executable: true)

        let both = WhisperLocator.locateServer(
            customPath: custom.path, home: temp.url,
            environment: [WhisperLocator.serverOverrideVariable: override.path]
        )
        #expect(both == override)
        #expect(WhisperLocator.locateServer(customPath: custom.path, home: temp.url, environment: [:]) == custom)
    }

    @Test func aPathThatIsNotAnExecutableFileIsIgnored() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let notExecutable = try makeFile("plain-file", in: temp.url, executable: false)
        let working = try makeFile("server", in: temp.url, executable: true)

        // A stale override does not hide the setting that works.
        let found = WhisperLocator.locateServer(
            customPath: working.path, home: temp.url,
            environment: [WhisperLocator.serverOverrideVariable: notExecutable.path]
        )
        #expect(found == working)
        // A folder is not a program.
        #expect(WhisperLocator.locateServer(customPath: temp.url.path, home: temp.url, environment: [:])
            != temp.url)
    }

    @Test func theModelIsFoundWhereTaskBarDownloadsIt() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        #expect(WhisperLocator.locateModel(modelsDirectory: temp.url, environment: [:]) == nil)

        let model = try makeFile(WhisperModelDownload.fileName, in: temp.url, executable: false)
        #expect(WhisperLocator.locateModel(modelsDirectory: temp.url, environment: [:]) == model)

        let mine = try makeFile("my-model.bin", in: temp.url, executable: false)
        #expect(WhisperLocator.locateModel(customPath: mine.path, modelsDirectory: temp.url, environment: [:]) == mine)
        let override = try makeFile("override.bin", in: temp.url, executable: false)
        #expect(WhisperLocator.locateModel(
            customPath: mine.path, modelsDirectory: temp.url,
            environment: [WhisperLocator.modelOverrideVariable: override.path]
        ) == override)
    }

    @Test func aFolderIsNotAModel() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        #expect(WhisperLocator.locateModel(customPath: temp.url.path, modelsDirectory: temp.url, environment: [:]) == nil)
    }

    @Test func availabilityNamesWhatIsMissing() {
        let server = URL(fileURLWithPath: "/bin/true")
        let model = URL(fileURLWithPath: "/tmp/model.bin")

        #expect(WhisperAvailability(server: server, model: model) == .ready(server: server, model: model))
        #expect(WhisperAvailability(server: nil, model: model) == .missingServer)
        #expect(WhisperAvailability(server: server, model: nil) == .missingModel)
        #expect(WhisperAvailability(server: nil, model: nil) == .missingBoth)

        #expect(WhisperAvailability.ready(server: server, model: model).missingText == nil)
        #expect(WhisperAvailability.missingServer.missingText?.contains("brew install whisper-cpp") == true)
        #expect(WhisperAvailability.missingBoth.needsServer && WhisperAvailability.missingBoth.needsModel)
        #expect(!WhisperAvailability.missingModel.needsServer)
        #expect(WhisperAvailability.ready(server: server, model: model).isReady)
        #expect(!WhisperAvailability.missingModel.isReady)
    }

    @Test func theDownloadComesFromTheModelRepositoryAndIsTheQuantisedTurboModel() {
        #expect(WhisperModelDownload.url.absoluteString
            == "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin")
        #expect(WhisperModelDownload.url.lastPathComponent == WhisperModelDownload.fileName)
        #expect(WhisperModelDownload.host == "huggingface.co")
        #expect(WhisperModelDownload.sizeText == "574 MB")
    }

    @Test func aDownloadIsCompleteOnlyAtTheExactSize() {
        let expected = WhisperModelDownload.expectedBytes
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: nil) == .complete)
        #expect(WhisperModelDownload.verify(received: expected - 1, reportedLength: nil)
            == .wrongSize(received: expected - 1, expected: expected))
        // The server's own length wins when the published file has changed.
        #expect(WhisperModelDownload.verify(received: 1_000, reportedLength: 1_000) == .complete)
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: 1_000)
            == .wrongSize(received: expected, expected: 1_000))
        // A length of zero or less is no information.
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: -1) == .complete)
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: 0) == .complete)
    }

    @Test func theDownloadNeedsRoomForTheModelAndAMargin() {
        #expect(!WhisperModelDownload.hasRoom(available: 0))
        #expect(!WhisperModelDownload.hasRoom(available: WhisperModelDownload.expectedBytes))
        #expect(WhisperModelDownload.hasRoom(available: 2_000_000_000))
    }

    @Test func aPartialDownloadSitsNextToItsDestination() {
        let destination = URL(fileURLWithPath: "/models/ggml-large-v3-turbo-q5_0.bin")
        let partial = WhisperModelDownload.partialFile(for: destination)
        #expect(partial.deletingLastPathComponent() == destination.deletingLastPathComponent())
        #expect(partial != destination)
        #expect(partial.lastPathComponent.hasPrefix(destination.lastPathComponent))
    }

    @Test func theModelsFolderIsInsideTheSupportFolder() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        #expect(temp.paths.modelsDirectory.path.hasPrefix(temp.paths.supportDirectory.path))
        #expect(temp.paths.modelsDirectory.lastPathComponent == "Models")
    }
}
