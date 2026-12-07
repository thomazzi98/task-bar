import Foundation
import Testing
@testable import TaskBarCore

@Suite("Whisper server protocol")
struct WhisperServerProtocolTests {
    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    @Test func theServerListensOnThisMachineOnTheChosenPort() {
        let arguments = WhisperServerProtocol.arguments(model: URL(fileURLWithPath: "/models/m.bin"), port: 51234)
        #expect(arguments == ["-m", "/models/m.bin", "--host", "127.0.0.1", "--port", "51234", "-t", "4"])
    }

    @Test func theConvertOptionIsNeverUsedBecauseItWritesTheAudioToDisk() {
        let arguments = WhisperServerProtocol.arguments(model: URL(fileURLWithPath: "/m.bin"), port: 1)
        #expect(!arguments.contains("--convert"))
        #expect(!arguments.contains("--tmp-dir"))
    }

    @Test func addressesPointAtLoopback() {
        #expect(WhisperServerProtocol.url(port: 8080, path: WhisperServerProtocol.healthPath)?.absoluteString
            == "http://127.0.0.1:8080/health")
        #expect(WhisperServerProtocol.url(port: 8080, path: WhisperServerProtocol.inferencePath)?.absoluteString
            == "http://127.0.0.1:8080/inference")
    }

    @Test func eachMeetingLanguageHasItsTwoLetterCode() {
        #expect(WhisperServerProtocol.languageCode(for: .portugueseBrazil) == "pt")
        #expect(WhisperServerProtocol.languageCode(for: .englishUS) == "en")
    }

    @Test func aRequestCarriesTheAudioTheLanguageAndThePromptAsFormFields() {
        let wav = Data([0x52, 0x49, 0x46, 0x46, 0x00, 0xFF])
        let encoded = WhisperServerProtocol.encode(
            WhisperServerProtocol.Request(wav: wav, language: "pt", prompt: "Kubernetes, webhook"),
            boundary: "BOUNDARY"
        )
        #expect(encoded.contentType == "multipart/form-data; boundary=BOUNDARY")
        let body = text(encoded.body)
        #expect(body.contains("name=\"language\"\r\n\r\npt\r\n"))
        #expect(body.contains("name=\"prompt\"\r\n\r\nKubernetes, webhook\r\n"))
        #expect(body.contains("name=\"response_format\"\r\n\r\njson\r\n"))
        #expect(body.contains("name=\"temperature\"\r\n\r\n0.0\r\n"))
        #expect(body.contains("name=\"temperature_inc\"\r\n\r\n0.0\r\n"))
        #expect(body.contains("name=\"file\"; filename=\"speech.wav\""))
        #expect(body.hasSuffix("\r\n--BOUNDARY--\r\n"))
        // The audio goes through byte for byte.
        #expect(encoded.body.range(of: wav) != nil)
    }

    @Test func aRequestWithoutAPromptLeavesTheFieldOut() {
        let encoded = WhisperServerProtocol.encode(WhisperServerProtocol.Request(wav: Data(), language: "en"), boundary: "B")
        #expect(!text(encoded.body).contains("name=\"prompt\""))
        let empty = WhisperServerProtocol.encode(WhisperServerProtocol.Request(wav: Data(), language: "en", prompt: ""), boundary: "B")
        #expect(!text(empty.body).contains("name=\"prompt\""))
    }

    @Test func eachRequestGetsABoundaryOfItsOwn() {
        let request = WhisperServerProtocol.Request(wav: Data(), language: "en")
        #expect(WhisperServerProtocol.encode(request).contentType != WhisperServerProtocol.encode(request).contentType)
    }

    @Test func theTextOfAnAnswerIsReadAndItsWhitespaceTidied() throws {
        let answer = Data(#"{"text":"  Vamos fazer o\n deploy   do pull request.\n"}"#.utf8)
        #expect(try WhisperServerProtocol.parse(answer) == "Vamos fazer o deploy do pull request.")
        #expect(try WhisperServerProtocol.parse(Data(#"{"text":""}"#.utf8)).isEmpty)
        #expect(try WhisperServerProtocol.parse(Data(#"{"text":"Olá, é isso."}"#.utf8)) == "Olá, é isso.")
    }

    @Test func anErrorFromTheServerIsReported() {
        #expect(throws: WhisperServerProtocol.ResponseError.server("failed to read WAV file")) {
            try WhisperServerProtocol.parse(Data(#"{"error":"failed to read WAV file"}"#.utf8))
        }
    }

    @Test func anAnswerThatIsNotTheExpectedJSONIsUnreadable() {
        for garbage in ["", "<html>500</html>", "[1,2]", #"{"other":1}"#, #"{"text":5}"#] {
            #expect(throws: WhisperServerProtocol.ResponseError.unreadable) {
                try WhisperServerProtocol.parse(Data(garbage.utf8))
            }
        }
    }
}

@Suite("WAV encoder")
struct WAVEncoderTests {
    private func littleEndian32(_ data: Data, at offset: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(data[offset + $1]) << UInt32(8 * $1) }
    }

    private func littleEndian16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    @Test func theHeaderDescribes16BitMonoPCMAtTheGivenRate() {
        let wav = WAVEncoder.encode([1, -2, 3], sampleRate: 16_000)
        #expect(wav.count == 44 + 6)
        #expect(String(decoding: wav[0..<4], as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav[8..<12], as: UTF8.self) == "WAVE")
        #expect(String(decoding: wav[12..<16], as: UTF8.self) == "fmt ")
        #expect(littleEndian32(wav, at: 4) == 36 + 6)
        #expect(littleEndian16(wav, at: 20) == 1) // PCM
        #expect(littleEndian16(wav, at: 22) == 1) // mono
        #expect(littleEndian32(wav, at: 24) == 16_000)
        #expect(littleEndian32(wav, at: 28) == 32_000)
        #expect(littleEndian16(wav, at: 32) == 2)
        #expect(littleEndian16(wav, at: 34) == 16)
        #expect(String(decoding: wav[36..<40], as: UTF8.self) == "data")
        #expect(littleEndian32(wav, at: 40) == 6)
    }

    @Test func theSamplesFollowTheHeaderLittleEndian() {
        let wav = WAVEncoder.encode([1, -2, 0x1234])
        #expect(Array(wav[44..<50]) == [0x01, 0x00, 0xFE, 0xFF, 0x34, 0x12])
    }

    @Test func noSamplesStillMakeAValidHeader() {
        let wav = WAVEncoder.encode([])
        #expect(wav.count == 44)
        #expect(littleEndian32(wav, at: 40) == 0)
    }
}
