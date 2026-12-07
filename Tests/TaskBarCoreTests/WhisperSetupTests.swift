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

    /// A file that starts like a whisper.cpp model, followed by `padding` bytes.
    private func makeModel(_ name: String, in directory: URL, padding: Int = 64) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try (WhisperModelFormat.magic + Data(repeating: 7, count: padding)).write(to: url)
        return url
    }

    @Test func theModelIsFoundWhereTaskBarDownloadsIt() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        #expect(WhisperLocator.locateModel(modelsDirectory: temp.url, environment: [:]) == nil)

        let model = try makeModel(WhisperModelDownload.fileName, in: temp.url)
        #expect(WhisperLocator.locateModel(modelsDirectory: temp.url, environment: [:]) == model)

        let mine = try makeModel("my-model.bin", in: temp.url)
        #expect(WhisperLocator.locateModel(customPath: mine.path, modelsDirectory: temp.url, environment: [:]) == mine)
        let override = try makeModel("override.bin", in: temp.url)
        #expect(WhisperLocator.locateModel(
            customPath: mine.path, modelsDirectory: temp.url,
            environment: [WhisperLocator.modelOverrideVariable: override.path]
        ) == override)
    }

    @Test func aFileThatIsNotAModelIsNotFoundAsOne() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let notes = try makeFile("notes.bin", in: temp.url, executable: false)
        #expect(WhisperLocator.locateModel(customPath: notes.path, modelsDirectory: temp.url, environment: [:]) == nil)

        // It does not hide the model that is there.
        let model = try makeModel(WhisperModelDownload.fileName, in: temp.url)
        #expect(WhisperLocator.locateModel(customPath: notes.path, modelsDirectory: temp.url, environment: [:]) == model)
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

    @Test func theSwitchShowsWhatThePersonChoseWhenEverythingIsThere() {
        let ready = WhisperAvailability.ready(server: URL(fileURLWithPath: "/bin/true"), model: URL(fileURLWithPath: "/tmp/m.bin"))
        #expect(ready.switchState(stored: true) == .init(isOn: true, isEnabled: true, caption: nil))
        #expect(ready.switchState(stored: false) == .init(isOn: false, isEnabled: true, caption: nil))
    }

    @Test func aSettingThatIsOnStaysVisiblyOnWhenAFileGoesMissing() {
        for availability in [WhisperAvailability.missingServer, .missingModel, .missingBoth] {
            let state = availability.switchState(stored: true)
            // Not switched off behind their back, and they can still switch it off.
            #expect(state.isOn)
            #expect(state.isEnabled)
            let caption = state.caption ?? ""
            #expect(caption.hasPrefix("Switched on, but not available now:"))
            #expect(caption.contains(availability.missingText ?? "?"))
            #expect(caption.contains("as soon as both are here"))
        }
    }

    @Test func aSettingThatIsOffCannotBeSwitchedOnUntilEverythingIsThere() {
        for availability in [WhisperAvailability.missingServer, .missingModel, .missingBoth] {
            let state = availability.switchState(stored: false)
            #expect(!state.isOn)
            #expect(!state.isEnabled)
            #expect(state.caption?.contains(availability.missingText ?? "?") == true)
        }
    }

    @Test func theDownloadComesFromTheModelRepositoryAndIsTheQuantisedTurboModel() {
        #expect(WhisperModelDownload.url.absoluteString
            == "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin")
        #expect(WhisperModelDownload.url.lastPathComponent == WhisperModelDownload.fileName)
        #expect(WhisperModelDownload.host == "huggingface.co")
        #expect(WhisperModelDownload.sizeText == "574 MB")
    }

    private let header = WhisperModelFormat.magic + Data(repeating: 0, count: 60)

    @Test func aDownloadIsCompleteWhenItIsTheModelsSizeAndStartsLikeAModel() {
        let expected = WhisperModelDownload.expectedBytes
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: nil, header: header) == .complete)
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: expected, header: header) == .complete)
        // A length of zero or less is no information.
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: -1, header: header) == .complete)
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: 0, header: header) == .complete)
    }

    @Test func theServersLengthIsNotTheStandardTheSizeIsMeasuredAgainst() {
        let expected = WhisperModelDownload.expectedBytes
        // Any body of any size, announced truthfully, used to pass: an error page, another file.
        #expect(WhisperModelDownload.verify(received: 1_000, reportedLength: 1_000, header: header)
            == .wrongSize(received: 1_000, expected: expected))
        #expect(WhisperModelDownload.verify(received: expected * 2, reportedLength: expected * 2, header: header)
            == .wrongSize(received: expected * 2, expected: expected))
        // A transfer that ended short of what the server announced is incomplete, whatever its size.
        #expect(WhisperModelDownload.verify(received: expected - 5, reportedLength: expected, header: header)
            == .wrongSize(received: expected - 5, expected: expected))
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: 1_000, header: header)
            == .wrongSize(received: expected, expected: 1_000))
    }

    @Test func theSizeMayBeTwoPercentOffAndNoMore() {
        let expected = WhisperModelDownload.expectedBytes
        #expect(WhisperModelDownload.sizeTolerance == 0.02)
        let allowed = Int64(Double(expected) * 0.02)
        for received in [expected - allowed, expected + allowed] {
            #expect(WhisperModelDownload.verify(received: received, reportedLength: received, header: header) == .complete)
        }
        for received in [expected - allowed - 1_000, expected + allowed + 1_000] {
            #expect(WhisperModelDownload.verify(received: received, reportedLength: received, header: header)
                == .wrongSize(received: received, expected: expected))
        }
        #expect(WhisperModelDownload.verify(received: 0, reportedLength: nil, header: Data())
            == .wrongSize(received: 0, expected: expected))
    }

    @Test func aBodyOfTheRightSizeThatIsNotAModelIsRefused() {
        let expected = WhisperModelDownload.expectedBytes
        let page = Data("<!doctype html><html>".utf8)
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: expected, header: page) == .notAModel)
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: nil, header: Data()) == .notAModel)
        #expect(WhisperModelDownload.verify(received: expected, reportedLength: nil, header: Data([0x6c, 0x6d])) == .notAModel)
    }

    @Test func theModelMarkerIsTheOneTheRealFileStartsWith() {
        // The first bytes of ggml-large-v3-turbo-q5_0.bin as published, read from the file.
        #expect(Array(WhisperModelFormat.magic) == [0x6c, 0x6d, 0x67, 0x67])
        #expect(String(decoding: WhisperModelFormat.magic, as: UTF8.self) == "lmgg")
        let real = Data([0x6c, 0x6d, 0x67, 0x67, 0x9a, 0xca, 0x00, 0x00, 0xdc, 0x05, 0x00, 0x00])
        #expect(WhisperModelFormat.isModel(header: real))
        #expect(!WhisperModelFormat.isModel(header: Data([0x67, 0x67, 0x6d, 0x6c])))
        #expect(!WhisperModelFormat.isModel(header: Data()))
    }

    @Test func aFileIsInspectedByItsFirstBytes() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let model = try makeModel("model.bin", in: temp.url)
        #expect(WhisperModelFormat.inspect(fileAt: model) == .model)
        // The marker alone is enough to be a model's start; nothing else is read.
        let bare = temp.url.appendingPathComponent("bare.bin")
        try WhisperModelFormat.magic.write(to: bare)
        #expect(WhisperModelFormat.inspect(fileAt: bare) == .model)

        let text = try makeFile("readme.txt", in: temp.url, executable: false)
        #expect(WhisperModelFormat.inspect(fileAt: text) == .notAModel)
        let empty = temp.url.appendingPathComponent("empty.bin")
        try Data().write(to: empty)
        #expect(WhisperModelFormat.inspect(fileAt: empty) == .notAModel)
        #expect(WhisperModelFormat.inspect(fileAt: temp.url.appendingPathComponent("missing.bin")) == .unreadable)
    }

    @Test func aProgramIsWhisperServerWhenItsHelpSaysSo() {
        // Lines of the real `whisper-server --help`.
        let real = """
        usage: whisper-server [options]
          -t N,      --threads N                 [4      ] number of threads to use during computation
          -l LANG,   --language LANG             [en     ] spoken language ('auto' for auto-detect)
          -m FNAME,  --model FNAME               [models/ggml-base.en.bin] model path
          --host HOST,                           [127.0.0.1] Hostname/ip-adress for the server
          --port PORT,                           [8080   ] Port number for the server
          --inference-path PATH,                 [/inference] Inference path for all requests
          --convert,                             [false  ] Convert audio to WAV, requires ffmpeg on the server
        """
        #expect(WhisperServerCheck.looksLikeWhisperServer(helpOutput: real))
        #expect(WhisperServerCheck.arguments == ["--help"])
    }

    @Test func otherProgramsAreNotMistakenForIt() {
        // Another server with the same flags for its own things.
        let llama = "usage: llama-server [options]\n  --host HOST  --port PORT  -m, --model FNAME  --ctx-size N"
        #expect(!WhisperServerCheck.looksLikeWhisperServer(helpOutput: llama))
        // The command line tool of the same project: no server in it.
        let cli = "usage: whisper-cli [options]\n  -m FNAME, --model FNAME\n  -l LANG, --language LANG\n  -f FNAME, --file FNAME"
        #expect(!WhisperServerCheck.looksLikeWhisperServer(helpOutput: cli))
        #expect(!WhisperServerCheck.looksLikeWhisperServer(helpOutput: ""))
        #expect(!WhisperServerCheck.looksLikeWhisperServer(helpOutput: "usage: ls [-@ABCFGHILOPRSTUWabcdefghiklmnopqrstuvwxy1%,] [file ...]"))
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
