import Foundation
import Testing
@testable import TaskBarCore

@Suite("Failures a person can read")
struct SourceFailureTests {
    /// A Core Audio status as the number the API returns.
    private func status(_ fourCharacters: String) -> Int32 {
        Int32(bitPattern: fourCharacters.utf8.reduce(0) { ($0 << 8) | UInt32($1) })
    }

    @Test func theStatusesTheTapAndTheAggregateDeviceReturnAreSorted() {
        // 560947818 is `'!obj'`, the number in "AudioHardwareCreateProcessTap failed ('!obj', 560947818)".
        #expect(SourceFailure(coreAudioStatus: 560_947_818) == .deviceChanged)
        for code in ["!dev", "!obj", "!str", "stop", "nrdy"] {
            #expect(SourceFailure(coreAudioStatus: status(code)) == .deviceChanged)
        }
        for code in ["nope", "!hog", "unop"] {
            #expect(SourceFailure(coreAudioStatus: status(code)) == .notAllowed)
        }
        for code in ["!dat", "fmt?"] {
            #expect(SourceFailure(coreAudioStatus: status(code)) == .unsupportedFormat)
        }
    }

    @Test func anUnknownStatusIsUnknownAndNeverTheNumber() {
        for value: Int32 in [0, -1, 12345, status("what"), status("who?"), Int32.min] {
            let failure = SourceFailure(coreAudioStatus: value)
            #expect(failure == .unknown)
            for speaker in [MeetingSpeaker.me, .them, nil] {
                #expect(!failure.line(for: speaker).contains("\(value)"))
            }
        }
    }

    @Test func everyKindHasOneLineForEverySourceWithoutSystemJargon() {
        let kinds: [SourceFailure] = [
            .deviceChanged, .notAllowed, .unsupportedFormat, .noDevice, .speechModelMissing, .speechModelDownload,
            .languageNotSupported, .recognitionWouldNotStart, .recognitionStopped, .unknown
        ]
        for kind in kinds {
            for speaker in [MeetingSpeaker.me, .them, nil] {
                let line = kind.line(for: speaker)
                #expect(!line.isEmpty)
                #expect(!line.contains("'"))
                #expect(!line.contains("Core Audio"))
                #expect(!line.contains("AudioHardware"))
                #expect(line.hasSuffix(".") || line.hasSuffix("?"))
            }
        }
    }

    @Test func aMissingDeviceIsAMicrophoneForOneSideAndAnOutputForTheOther() {
        #expect(SourceFailure.noDevice.line(for: .me).contains("microphone"))
        #expect(SourceFailure.noDevice.line(for: .them).contains("output"))
    }

    @Test func aRefusedMacCaptureSendsThePersonToTheRightPane() {
        #expect(SourceFailure.notAllowed.line(for: .them).contains("System Audio Recording"))
        #expect(SourceFailure.notAllowed.line(for: .me).contains("Microphone"))
    }

    @Test func theUnknownLineIsAboutTheSourceItHappenedTo() {
        #expect(SourceFailure.unknown.line(for: .me) == "It could not be started.")
        #expect(SourceFailure.unknown.line(for: nil) == "Audio capture could not be started.")
    }

    @Test func aLanguageSwitchThatFailedSaysWhyWhenItKnows() {
        #expect(SourceFailure.speechModelMissing.languageSwitchLine.contains("not installed"))
        #expect(SourceFailure.languageNotSupported.languageSwitchLine.contains("not supported"))
        #expect(SourceFailure.speechModelDownload.languageSwitchLine.contains("downloaded"))
        #expect(SourceFailure.unknown.languageSwitchLine == "Could not switch language.")
        #expect(SourceFailure.deviceChanged.languageSwitchLine == "Could not switch language.")
    }

    @Test func theNoticeReadsAsASentenceAfterTheSourceName() {
        var problems = SourceProblems()
        problems.set(SourceFailure.noDevice.line(for: .me), for: .me)
        problems.set(SourceFailure.notAllowed.line(for: .them), for: .them)
        let notice = problems.notice() ?? ""
        #expect(notice.hasPrefix("Microphone: No input device was found."))
        #expect(notice.contains("\nMac audio: macOS did not allow it."))
    }
}
