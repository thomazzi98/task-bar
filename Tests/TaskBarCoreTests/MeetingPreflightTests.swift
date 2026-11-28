import Foundation
import Testing
@testable import TaskBarCore

@Suite("Sound check verdict")
struct SoundCheckJudgeTests {
    private func measurement(
        failure: String? = nil, callbacks: Int = 300, peak: Float = 0, listened: TimeInterval = 3
    ) -> SoundCheckMeasurement {
        SoundCheckMeasurement(startFailure: failure, callbackCount: callbacks, peak: peak, listenedSeconds: listened)
    }

    @Test func aSoundAboveTheFloorIsHeard() {
        #expect(SoundCheckJudge.verdict(for: measurement(peak: 0.2)) == .heard)
        #expect(SoundCheckJudge.verdict(for: measurement(peak: 0.001)) == .heard)
    }

    @Test func heardSettlesItEvenIfCaptureRanBriefly() {
        #expect(SoundCheckJudge.verdict(for: measurement(peak: 0.3, listened: 0.8)) == .heard)
    }

    @Test func silenceOverTheWholeWindowIsSilent() {
        #expect(SoundCheckJudge.verdict(for: measurement(peak: 0)) == .silent(deviceCalledBack: true))
        // Below the floor counts as silence.
        #expect(SoundCheckJudge.verdict(for: measurement(peak: 0.00001)) == .silent(deviceCalledBack: true))
    }

    @Test func silenceWithoutAnyCallbackSaysSo() {
        #expect(SoundCheckJudge.verdict(for: measurement(callbacks: 0, peak: 0)) == .silent(deviceCalledBack: false))
    }

    @Test func silenceBeforeTheWindowHasPassedIsNotAVerdict() {
        // The first start waits for the permission prompt: capture that has hardly begun cannot
        // be judged, however quiet it was.
        #expect(SoundCheckJudge.verdict(for: measurement(callbacks: 0, peak: 0, listened: 0)) == .inconclusive)
        #expect(SoundCheckJudge.verdict(for: measurement(peak: 0, listened: 2.4)) == .inconclusive)
        #expect(SoundCheckJudge.verdict(for: measurement(peak: 0, listened: SoundCheckJudge.minimumListeningSeconds)) == .silent(deviceCalledBack: true))
    }

    @Test func aStartThatFailedIsReportedAsThat() {
        #expect(SoundCheckJudge.verdict(for: measurement(failure: "no device", peak: 0.5)) == .couldNotStart("no device"))
    }

    @Test func theResultsAreWordedForThePersonAndNeverClaimAConcealment() {
        #expect(SoundCheckVerdict.heard.title == "Heard this Mac's audio")
        #expect(SoundCheckVerdict.silent(deviceCalledBack: true).title
            == "TaskBar cannot hear this Mac's audio. macOS may have blocked it without telling you.")
        #expect(SoundCheckVerdict.heard.advice == nil)
        #expect(SoundCheckVerdict.silent(deviceCalledBack: true).suggestsPrivacySettings)
        #expect(!SoundCheckVerdict.inconclusive.suggestsPrivacySettings)
        #expect(SoundCheckVerdict.couldNotStart("boom").advice == "boom")
    }

    @Test func theCheckIsOfferedInAPauseOnceTheOtherSideIsReportedSilent() {
        func offered(
            otherSide: OtherSideStatus = .silent, mic: Bool = true, speaking: Bool = false
        ) -> Bool {
            SoundCheckJudge.offersCheckDuringMeeting(
                otherSide: otherSide, microphoneHasSpoken: mic, someoneIsSpeaking: speaking
            )
        }
        #expect(offered())
        // A quiet Mac is waiting, not broken, so it is not offered a check for being quiet.
        #expect(!offered(otherSide: .waiting))
        #expect(!offered(otherSide: .heard))
        #expect(!offered(mic: false))
        #expect(!offered(speaking: true))
    }
}

@Suite("Meeting preflight")
struct MeetingPreflightTests {
    private let timeZone = TimeZone(secondsFromGMT: 0) ?? .current

    private func inputs(
        microphone: MicrophoneAccess = .allowed,
        macAudio: MacAudioState = .heard(referenceDate),
        speechModel: SpeechModelState = .installed,
        language: MeetingLanguage = .englishUS,
        claude: String? = "~/.local/bin/claude",
        screen: ScreenAccess = .allowed,
        signIn: ClaudeSignIn = .unknown
    ) -> PreflightInputs {
        PreflightInputs(
            microphone: microphone, macAudio: macAudio, speechModel: speechModel, language: language,
            claudePath: claude, screen: screen, claudeSignIn: signIn
        )
    }

    private func item(_ kind: PreflightItem.Kind, in inputs: PreflightInputs) throws -> PreflightItem {
        try #require(MeetingPreflight.items(for: inputs, timeZone: timeZone).first { $0.kind == kind })
    }

    @Test func whenEverythingIsInOrderTheCardIsNotNeeded() {
        let items = MeetingPreflight.items(for: inputs(), timeZone: timeZone)
        #expect(items.map(\.kind) == [.microphone, .macAudio, .screen, .speechModel, .claudeCode])
        #expect(items.allSatisfy { $0.state == .ok })
        #expect(!MeetingPreflight.isNeeded(items))
    }

    @Test func aMicrophoneThatWasNeverAskedOffersToAllowIt() throws {
        let row = try item(.microphone, in: inputs(microphone: .notAsked))
        #expect(row.state == .needsAction)
        #expect(row.actions == [.allowMicrophone])
        #expect(row.isRequired)
    }

    @Test func aDeniedMicrophoneSendsThePersonToPrivacySettings() throws {
        let row = try item(.microphone, in: inputs(microphone: .denied))
        #expect(row.state == .needsAction)
        #expect(row.detail == "Access is off.")
        #expect(row.actions == [.openMicrophoneSettings])
        #expect(PreflightAction.openMicrophoneSettings.title == "Open Privacy Settings")
    }

    @Test func aRestrictedMicrophoneHasNothingToTry() throws {
        let row = try item(.microphone, in: inputs(microphone: .restricted))
        #expect(row.state == .needsAction)
        #expect(row.actions.isEmpty)
    }

    @Test func theMacAudioStartsUntestedAsGreyInformationWithASoundCheck() throws {
        let row = try item(.macAudio, in: inputs(macAudio: .untested))
        #expect(row.state == .notice)
        #expect(row.detail.hasPrefix("Will ask when you start"))
        #expect(row.actions == [.soundCheck])
        #expect(!row.isRequired)
        #expect(MeetingPreflight.isNeeded(MeetingPreflight.items(for: inputs(macAudio: .untested), timeZone: timeZone)))
    }

    @Test func aRunningSoundCheckIsWorkingAndSaysWhatItIsWaitingFor() throws {
        let starting = try item(.macAudio, in: inputs(macAudio: .checking(isListening: false)))
        #expect(starting.state == .working)
        #expect(starting.detail.contains("macOS may ask for permission"))
        #expect(starting.actions.isEmpty)

        let listening = try item(.macAudio, in: inputs(macAudio: .checking(isListening: true)))
        #expect(listening.state == .working)
        #expect(listening.detail.hasPrefix("Listening"))
    }

    @Test func aRememberedCheckShowsWhenItSucceeded() throws {
        let row = try item(.macAudio, in: inputs(macAudio: .heard(Date(timeIntervalSince1970: 1_795_000_000))))
        #expect(row.state == .ok)
        #expect(row.detail == "Heard on 18 Nov")
        #expect(row.actions == [.soundCheck])
    }

    @Test func aSilentCheckExplainsAndOffersThePermissionAndAnotherTry() throws {
        let row = try item(.macAudio, in: inputs(macAudio: .blocked(.silent(deviceCalledBack: true))))
        #expect(row.state == .notice)
        #expect(row.detail == "TaskBar cannot hear this Mac's audio. macOS may have blocked it without telling you.")
        #expect(row.hint != nil)
        #expect(row.actions == [.openSystemAudioSettings, .soundCheck])
    }

    @Test func aCheckThatWasCutShortOnlyOffersAnotherTry() throws {
        let row = try item(.macAudio, in: inputs(macAudio: .blocked(.inconclusive)))
        #expect(row.actions == [.soundCheck])
    }

    @Test func theSpeechModelRowFollowsItsState() throws {
        #expect(MeetingPreflight.items(for: inputs(speechModel: .unknown), timeZone: timeZone).map(\.kind) == [.microphone, .macAudio, .screen, .claudeCode])

        let missing = try item(.speechModel, in: inputs(speechModel: .notInstalled, language: .portugueseBrazil))
        #expect(missing.state == .notice)
        #expect(missing.detail == "Português (Brasil) is not downloaded yet")
        #expect(missing.actions == [.downloadSpeechModel])

        let downloading = try item(.speechModel, in: inputs(speechModel: .downloading(0.42), language: .portugueseBrazil))
        #expect(downloading.state == .working)
        #expect(downloading.detail == "Downloading the Brazilian Portuguese speech model… 42%")
        #expect(try item(.speechModel, in: inputs(speechModel: .downloading(nil))).detail == "Downloading the English speech model…")

        let failed = try item(.speechModel, in: inputs(speechModel: .failed("No network")))
        #expect(failed.state == .notice)
        #expect(failed.hint == "No network")
        #expect(failed.actions == [.downloadSpeechModel])

        #expect(try item(.speechModel, in: inputs(speechModel: .unsupported)).state == .notice)
    }

    @Test func aMissingClaudeCodeIsANoticeAndNeverReasonToShowTheCard() throws {
        let row = try item(.claudeCode, in: inputs(claude: nil))
        #expect(row.state == .notice)
        #expect(row.detail == "Not found: answers are off, recording still works")
        #expect(!MeetingPreflight.isNeeded(MeetingPreflight.items(for: inputs(claude: nil), timeZone: timeZone)))
        #expect(try item(.claudeCode, in: inputs()).detail == "~/.local/bin/claude")
    }

    @Test func claudeCodeSaysWhetherItIsSignedIn() throws {
        let signedIn = try item(.claudeCode, in: inputs(signIn: .signedIn))
        #expect(signedIn.state == .ok)
        #expect(signedIn.detail == "Signed in")

        let signedOut = try item(.claudeCode, in: inputs(signIn: .signedOut))
        #expect(signedOut.state == .notice)
        #expect(signedOut.detail == "Not signed in: run `claude` in a terminal")
        #expect(signedOut.actions == [.copySignInCommand])
        #expect(PreflightAction.copySignInCommand.title == "Copy command")
        #expect(MeetingPreflight.isNeeded(MeetingPreflight.items(for: inputs(signIn: .signedOut), timeZone: timeZone)))
    }

    @Test func everyButtonSaysWhatHappensWhenItIsPressed() {
        // Sound check and Screen are names, and stay names; the tooltip is what says what they do.
        #expect(PreflightAction.soundCheck.help == "Plays a short sound and checks TaskBar hears it")
        #expect(MeetingLabels.screenKeyHelp == "send a picture of your screen with the question")
        for action in PreflightAction.allCases {
            #expect(!action.help.isEmpty)
            // A tooltip that only repeats the label tells nothing.
            #expect(action.help.lowercased() != action.title.lowercased())
        }
    }

    @Test func theScreenRowIsOptionalInformationAndOffersToAllowIt() throws {
        let off = try item(.screen, in: inputs(screen: .notAllowed))
        #expect(off.title == "Screen (for the Screen key)")
        #expect(off.state == .notice)
        #expect(off.actions == [.allowScreen])
        #expect(PreflightAction.allowScreen.title == "Allow")
        #expect(!off.isRequired)

        let asked = try item(.screen, in: inputs(screen: .requested))
        #expect(asked.state == .notice)
        #expect(asked.actions == [.openScreenSettings])
        #expect(!asked.detail.lowercased().contains("quit"))

        #expect(try item(.screen, in: inputs(screen: .allowed)).state == .ok)
    }

    @Test func theScreenRowNeverBringsTheCardByItself() {
        let items = MeetingPreflight.items(for: inputs(screen: .notAllowed), timeZone: timeZone)
        #expect(!MeetingPreflight.isNeeded(items))
        // Once the card is shown for another reason, the row is on it.
        let withMic = MeetingPreflight.items(for: inputs(microphone: .notAsked, screen: .notAllowed), timeZone: timeZone)
        #expect(MeetingPreflight.isNeeded(withMic))
        #expect(withMic.contains { $0.kind == .screen })
    }

    @Test func onlyTheMicrophoneCanNeedAction() {
        let worst = MeetingPreflight.items(
            for: inputs(
                microphone: .denied, macAudio: .blocked(.silent(deviceCalledBack: false)), speechModel: .failed("x"),
                claude: nil, screen: .notAllowed
            ),
            timeZone: timeZone
        )
        #expect(worst.filter { $0.state == .needsAction }.map(\.kind) == [.microphone])
    }

    @Test func onlyTheMicrophoneIsRequired() {
        let required = MeetingPreflight.items(for: inputs(microphone: .denied, macAudio: .untested, speechModel: .notInstalled, claude: nil), timeZone: timeZone)
            .filter(\.isRequired)
        #expect(required.map(\.kind) == [.microphone])
    }

    @Test func theCardNeedsRoomForTheLinesItsRowsTake() {
        let compact = MeetingPreflight.items(for: inputs(), timeZone: timeZone)
        let wordy = MeetingPreflight.items(for: inputs(macAudio: .blocked(.silent(deviceCalledBack: true))), timeZone: timeZone)
        #expect(MeetingPreflight.height(of: []) == 0)
        #expect(MeetingPreflight.height(of: compact) > 0)
        #expect(MeetingPreflight.height(of: wordy) > MeetingPreflight.height(of: compact) + 2 * 14)
    }

    @Test func oneButtonStandsBesideTheTextAndSeveralGoUnderIt() throws {
        let single = try item(.microphone, in: inputs(microphone: .notAsked))
        #expect(!single.buttonsWrap)

        let several = try item(.macAudio, in: inputs(macAudio: .blocked(.silent(deviceCalledBack: true))))
        #expect(several.buttonsWrap)
        var withOneButton = several
        withOneButton.actions = [.soundCheck]
        #expect(MeetingPreflight.height(of: several) > MeetingPreflight.height(of: withOneButton))
    }

    @Test func aRowTakesRoomForItsQuietLineToo() throws {
        let plain = try item(.macAudio, in: inputs(macAudio: .untested))
        var withHint = plain
        withHint.hint = "Allow TaskBar under System Audio Recording."
        #expect(MeetingPreflight.height(of: withHint) > MeetingPreflight.height(of: plain))
    }

    @Test func noRowEverClaimsAConcealment() {
        let states: [PreflightInputs] = [
            inputs(microphone: .notAsked, macAudio: .untested, speechModel: .notInstalled, claude: nil),
            inputs(microphone: .denied, macAudio: .blocked(.silent(deviceCalledBack: false)), speechModel: .failed("x")),
            inputs(microphone: .restricted, macAudio: .blocked(.couldNotStart("y")), speechModel: .downloading(0.5))
        ]
        for state in states {
            for row in MeetingPreflight.items(for: state, timeZone: timeZone) {
                let text = "\(row.title) \(row.detail) \(row.hint ?? "")".lowercased()
                for word in ["hidden", "invisible", "private"] { #expect(!text.contains(word)) }
            }
        }
    }

    @Test func theSpeakersHintIsTheOneInTheSpec() {
        #expect(MeetingPreflight.speakersHint
            == "Using speakers: your microphone also hears the others. Headphones give a cleaner transcript.")
    }
}

@Suite("Questions after a meeting in assistant.md")
struct PostMeetingLogTests {
    private let zone = TimeZone(secondsFromGMT: 0) ?? .current

    @Test func theEntryIsHeadedByWhenItWasAskedAndKeepsTheQuestionOnOneLine() {
        let entry = MeetingAssistantLog.entry(
            afterMeetingQuestion: "What did Ana\nsay about refunds?", answer: "  She will confirm on Monday.  \n",
            askedAt: referenceDate, timeZone: zone
        )
        #expect(entry.contains("## [after the meeting, 2026-11-18 11:06] Question"))
        #expect(entry.contains("> What did Ana say about refunds?"))
        #expect(entry.hasSuffix("She will confirm on Monday.\n"))
    }

    @Test func aNewFileGetsItsHeaderAndLaterEntriesFollowIt() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let folder = MeetingFolder(url: directory.url.appendingPathComponent("meeting", isDirectory: true))
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)

        let first = MeetingAssistantLog.entry(afterMeetingQuestion: "One?", answer: "First.", askedAt: referenceDate, timeZone: zone)
        let second = MeetingAssistantLog.entry(afterMeetingQuestion: "Two?", answer: "Second.", askedAt: referenceDate.addingTimeInterval(60), timeZone: zone)
        try MeetingAssistantLog.append(first, to: folder)
        try MeetingAssistantLog.append(second, to: folder)

        let text = try String(contentsOf: folder.assistantFile, encoding: .utf8)
        #expect(text.hasPrefix(MeetingAssistantLog.fileHeader))
        #expect(text.components(separatedBy: "# Assistant").count == 2)
        let firstRange = try #require(text.range(of: "> One?"))
        let secondRange = try #require(text.range(of: "> Two?"))
        #expect(firstRange.lowerBound < secondRange.lowerBound)
    }

    @Test func anExistingFileKeepsWhatIsAlreadyInIt() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let folder = MeetingFolder(url: directory.url.appendingPathComponent("meeting", isDirectory: true))
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        try MeetingFolderWriter.write(MeetingAssistantLog.fileHeader + "\n## [00:12] Answer\n\nLive answer.\n", to: folder.assistantFile)

        try MeetingAssistantLog.append(
            MeetingAssistantLog.entry(afterMeetingQuestion: "Later?", answer: "Yes.", askedAt: referenceDate, timeZone: zone),
            to: folder
        )
        let text = try String(contentsOf: folder.assistantFile, encoding: .utf8)
        #expect(text.contains("Live answer."))
        #expect(text.contains("> Later?"))
        #expect(text.components(separatedBy: "# Assistant").count == 2)
    }
}
