import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

private func result(
    file: URL? = URL(fileURLWithPath: "/tmp/a/2026-11-28 1430 Safari.mp4"),
    reason: ScreenRecordingEndReason = .stoppedByPerson,
    microphone: RecordedAudio = .recorded,
    systemAudio: RecordedAudio = .recorded,
    isMovie: Bool = false,
    hasNoPicture: Bool = false,
    isLeftForRecovery: Bool = false
) -> ScreenRecordingResult {
    ScreenRecordingResult(
        file: file, duration: 134, bytes: 9_000_000, size: RecordingPixelSize(width: 1920, height: 1080),
        systemAudio: systemAudio, microphone: microphone, reason: reason, isMovieInsteadOfMP4: isMovie,
        hasNoPicture: hasNoPicture, isLeftForRecovery: isLeftForRecovery
    )
}

@Suite("Screen recording: where a recording goes")
struct ScreenRecordingPlacementTests {
    private let recordings = URL(fileURLWithPath: "/tmp/Movies/TaskBar Recordings", isDirectory: true)
    private let meeting = LiveMeetingRecording(
        id: UUID(), folder: MeetingFolder(url: URL(fileURLWithPath: "/tmp/Meetings/2026-11-28 1400 Review", isDirectory: true))
    )

    @Test func aRecordingOnItsOwnGoesToTheRecordingsFolder() {
        let placement = ScreenRecordingPlacement.decide(meeting: nil, recordingsFolder: recordings, revealsInFinder: true)
        #expect(placement.folder == recordings)
        #expect(placement.meeting == nil)
        #expect(!placement.belongsToMeeting)
    }

    @Test func aRecordingThatStartsDuringAMeetingBelongsToItAndIsWrittenInItsFolder() {
        let placement = ScreenRecordingPlacement.decide(meeting: meeting, recordingsFolder: recordings, revealsInFinder: true)
        #expect(placement.belongsToMeeting)
        #expect(placement.meeting?.id == meeting.id)
        #expect(placement.folder == meeting.folder.url.appendingPathComponent("recordings", isDirectory: true))
    }

    @Test func finderShowsOnlyTheFileOfARecordingOnItsOwnAndOnlyWhenAsked() {
        #expect(ScreenRecordingPlacement.decide(meeting: nil, recordingsFolder: recordings, revealsInFinder: true).revealsWhenDone)
        #expect(!ScreenRecordingPlacement.decide(meeting: nil, recordingsFolder: recordings, revealsInFinder: false).revealsWhenDone)
        // Nothing pops up over a call, whatever the setting says.
        #expect(!ScreenRecordingPlacement.decide(meeting: meeting, recordingsFolder: recordings, revealsInFinder: true).revealsWhenDone)
    }

    @Test func thePickerSaysWhereTheFileWillGoOnlyWhenItIsTheMeetings() {
        #expect(ScreenRecordingPlacement.pickerNote(meetingIsLive: false) == nil)
        #expect(ScreenRecordingPlacement.pickerNote(meetingIsLive: true) == ScreenRecordingPlacement.meetingNote)
    }
}

@Suite("Screen recording: what is said when it ends")
struct ScreenRecordingOutcomeTests {
    @Test func aRecordingThePersonStoppedThatWentAsAskedHasNothingToReport() {
        let outcome = ScreenRecordingOutcome(result: result(), subject: "Safari", endedByItself: false)
        #expect(outcome.isEmpty)
        #expect(outcome.notification == nil)
        #expect(outcome.rowNote == nil)
    }

    @Test func aRecordingThatEndedByItselfGivesTheReasonAndSaysItIsSaved() {
        let outcome = ScreenRecordingOutcome(result: result(reason: .windowClosed), subject: "Safari", endedByItself: true)
        #expect(outcome.notices == [ScreenRecordingEndReason.windowClosed.sentence])
        #expect(outcome.notification?.body.contains("saved") == true)
        #expect(outcome.rowNote == outcome.notices.first)
    }

    @Test func stoppingFromMacOSIsToldBecauseThePersonDidNotStopItHere() {
        let outcome = ScreenRecordingOutcome(result: result(reason: .stoppedFromSystem), subject: "Display", endedByItself: true)
        #expect(outcome.notices == [ScreenRecordingEndReason.stoppedFromSystem.sentence])
        #expect(outcome.notification != nil)
    }

    @Test func theReasonOfAStopThePersonMadeIsNotRepeatedToThem() {
        let outcome = ScreenRecordingOutcome(result: result(reason: .stoppedByPerson), subject: "Safari", endedByItself: false)
        #expect(!outcome.notices.contains(ScreenRecordingEndReason.stoppedByPerson.sentence))
    }

    @Test func aMicrophoneMacOSDidNotAllowIsSaidAfterwardsAndSaysWhy() {
        let outcome = ScreenRecordingOutcome(result: result(microphone: .notAllowed), subject: "Safari", endedByItself: false)
        #expect(outcome.notices == [RecordedAudio.notAllowed.sentence(for: .microphone) ?? ""])
        #expect(outcome.notices.first?.contains("microphone") == true)
        #expect(outcome.notification != nil)
    }

    @Test func aMicrophoneThatWasOnButSilentIsToldApartFromOneThatWasRefused() {
        let silent = ScreenRecordingOutcome(result: result(microphone: .nothingArrived), subject: "Safari", endedByItself: false)
        let refused = ScreenRecordingOutcome(result: result(microphone: .notAllowed), subject: "Safari", endedByItself: false)
        #expect(silent.notices.count == 1)
        #expect(silent.notices != refused.notices)
    }

    @Test func aMicrophoneThePersonSwitchedOffIsNotAProblem() {
        let outcome = ScreenRecordingOutcome(result: result(microphone: .notRequested), subject: "Safari", endedByItself: false)
        #expect(outcome.isEmpty)
    }

    @Test func aQuietMacIsNotAProblemEither() {
        // Nothing playing delivers no audio at all, which is the usual case and not worth a banner.
        let outcome = ScreenRecordingOutcome(result: result(systemAudio: .nothingArrived), subject: "Safari", endedByItself: false)
        #expect(outcome.isEmpty)
    }

    @Test func aMovieKeptInsteadOfAnMP4IsSaidToStillPlay() {
        let outcome = ScreenRecordingOutcome(result: result(isMovie: true), subject: "Safari", endedByItself: false)
        #expect(outcome.notices.count == 1)
        #expect(outcome.notices.first?.contains("plays") == true)
    }

    @Test func everythingThatWentWrongIsSaidInOrderReasonFirst() {
        let outcome = ScreenRecordingOutcome(
            result: result(reason: .diskNearlyFull, microphone: .notAllowed, isMovie: true), subject: "Safari", endedByItself: true
        )
        #expect(outcome.notices.count == 3)
        #expect(outcome.notices.first == ScreenRecordingEndReason.diskNearlyFull.sentence)
    }

    @Test func aRecordingThatEndedBeforeAnyPictureHasNoFileAndDoesNotClaimToBeSaved() {
        let outcome = ScreenRecordingOutcome(result: result(file: nil, reason: .windowClosed), subject: "Safari", endedByItself: true)
        #expect(outcome.savedNothing)
        #expect(!outcome.isLeftForRecovery)
        #expect(outcome.notices.count == 1)
        // The reason says "what was recorded is saved", which is not true of a recording with no file.
        #expect(!outcome.notices.contains(ScreenRecordingEndReason.windowClosed.sentence))
        #expect(outcome.meetingEntry(startedAt: referenceDate, in: MeetingFolder(url: URL(fileURLWithPath: "/tmp/m"))) == nil)
    }

    // MARK: The Mac went to sleep

    @Test func aRecordingStoppedForSleepIsToldAsOneThePersonDidNotStop() {
        // The recorder only knows it was stopped, so it says the person did it.
        let outcome = ScreenRecordingOutcome(result: result(reason: .stoppedByPerson), subject: "Safari", endedByItself: false, endedForSleep: true)
        #expect(outcome.endedByItself)
        #expect(outcome.notices == [ScreenRecordingLabels.stoppedForSleep])
        #expect(ScreenRecordingLabels.stoppedForSleep.contains("saved"))
        // The same sentence on the row, in the last result and in the banner.
        #expect(outcome.rowNote == ScreenRecordingLabels.stoppedForSleep)
        #expect(outcome.notification?.title == "Screen recording ended")
        #expect(outcome.notification?.body == ScreenRecordingLabels.stoppedForSleep)
    }

    @Test func aRecordingThatAlreadyEndedForAReasonOfItsOwnKeepsThatReasonThroughSleep() {
        let outcome = ScreenRecordingOutcome(result: result(reason: .windowClosed), subject: "Safari", endedByItself: true, endedForSleep: true)
        #expect(outcome.notices == [ScreenRecordingEndReason.windowClosed.sentence])
    }

    @Test func aStopTheSleepDidNotMakeStaysTheStopThePersonMade() {
        let outcome = ScreenRecordingOutcome(result: result(), subject: "Safari", endedByItself: false, endedForSleep: false)
        #expect(!outcome.endedByItself)
        #expect(outcome.isEmpty)
    }

    @Test func theSleepSentenceInTheMeetingsRecordSaysWhyItEndedEarly() throws {
        let folder = MeetingFolder(url: URL(fileURLWithPath: "/tmp/Meetings/2026-11-28 1400 Review", isDirectory: true))
        let file = folder.recordingsDirectory.appendingPathComponent("a.mp4")
        let outcome = ScreenRecordingOutcome(result: result(file: file), subject: "Safari", endedByItself: false, endedForSleep: true)
        #expect(outcome.meetingEntry(startedAt: referenceDate, in: folder)?.endNote == ScreenRecordingLabels.stoppedForSleep)
    }

    // MARK: A start given up

    @Test func aStartTheCardGaveUpLeavesNothingToShowOrSay() {
        let outcome = ScreenRecordingOutcome(result: result(file: nil), subject: "Safari", endedByItself: false, cancelledDuringStart: true)
        #expect(outcome.isCancelledBeforeStarting)
        #expect(outcome.isEmpty)
        #expect(outcome.notification == nil)
        #expect(outcome.rowNote == nil)
    }

    @Test func aStartGivenUpTooLateToCancelIsTheRecordingItBecameAndIsShown() {
        // The recorder had started by the time the stop reached it: there is a file, and it is the person's.
        let outcome = ScreenRecordingOutcome(result: result(), subject: "Safari", endedByItself: false, cancelledDuringStart: true)
        #expect(!outcome.isCancelledBeforeStarting)
        #expect(outcome.file != nil)
    }

    @Test func aRecordingWithNoFileThatWasNotCancelledStillSaysNothingWasSaved() {
        let outcome = ScreenRecordingOutcome(result: result(file: nil, reason: .windowClosed), subject: "Safari", endedByItself: true)
        #expect(!outcome.isCancelledBeforeStarting)
        #expect(outcome.savedNothing)
        #expect(!outcome.isEmpty)
    }

    // MARK: What the engine now reports

    @Test func soundThatMostlyArrivedTooLateIsSaidInTheEnginesWords() throws {
        let outcome = ScreenRecordingOutcome(result: result(microphone: .mostlyLost), subject: "Safari", endedByItself: false)
        let sentence = try #require(RecordedAudio.mostlyLost.sentence(for: .microphone))
        #expect(outcome.notices == [sentence])
        #expect(outcome.notification?.body == sentence)
        let mac = ScreenRecordingOutcome(result: result(systemAudio: .mostlyLost), subject: "Safari", endedByItself: false)
        #expect(mac.notices == [try #require(RecordedAudio.mostlyLost.sentence(for: .system))])
    }

    @Test func aFileWithSoundAndNoPictureIsSavedAndSaysSo() {
        let outcome = ScreenRecordingOutcome(result: result(hasNoPicture: true), subject: "Safari", endedByItself: false)
        #expect(outcome.hasNoPicture)
        #expect(!outcome.savedNothing)
        #expect(outcome.notices.count == 1)
        #expect(outcome.notification?.title == "Screen recording saved")
        // It is the file's own sentence, so a meeting's document keeps it with the file.
        let folder = MeetingFolder(url: URL(fileURLWithPath: "/tmp/Meetings/m", isDirectory: true))
        let inFolder = ScreenRecordingOutcome(
            result: result(file: folder.recordingsDirectory.appendingPathComponent("a.mp4"), hasNoPicture: true),
            subject: "Safari", endedByItself: false
        )
        #expect(inFolder.meetingEntry(startedAt: referenceDate, in: folder)?.endNote == inFolder.recordingNotices.first)
    }

    @Test func aRecordingLeftForTheNextLaunchIsNotAFailureAndHasNoFileToShow() {
        let outcome = ScreenRecordingOutcome(
            result: result(file: nil, reason: .stoppedByPerson, isLeftForRecovery: true), subject: "Safari", endedByItself: false
        )
        #expect(outcome.isLeftForRecovery)
        #expect(!outcome.savedNothing)
        #expect(outcome.file == nil)
        #expect(outcome.notices.count == 1)
        #expect(outcome.notices.first?.contains("next time TaskBar starts") == true)
        #expect(outcome.notification?.title == "Screen recording not finished yet")
    }

    @Test func aRecordingLeftForRecoveryIsNotWrittenIntoAMeetingBecauseThereIsNoFileYet() {
        let folder = MeetingFolder(url: URL(fileURLWithPath: "/tmp/Meetings/m", isDirectory: true))
        let outcome = ScreenRecordingOutcome(
            result: result(file: nil, isLeftForRecovery: true), subject: "Safari", endedByItself: false
        )
        #expect(outcome.meetingEntry(startedAt: referenceDate, in: folder) == nil)
    }

    @Test func theMeetingsRecordKeepsWhatHappenedToTheSoundsInFieldsOfTheirOwn() throws {
        let folder = MeetingFolder(url: URL(fileURLWithPath: "/tmp/Meetings/m", isDirectory: true))
        let outcome = ScreenRecordingOutcome(
            result: result(
                file: folder.recordingsDirectory.appendingPathComponent("a.mp4"), microphone: .mostlyLost, systemAudio: .notAllowed
            ),
            subject: "Safari", endedByItself: false
        )
        let entry = try #require(outcome.meetingEntry(startedAt: referenceDate, in: folder))
        #expect(entry.microphone == .mostlyLost)
        #expect(entry.systemAudio == .notAllowed)
        // The sounds are not repeated in the note.
        #expect(entry.endNote == nil)
        // And a row built from the entry says them again, in the engine's words.
        let item = ScreenRecordingItem(
            file: URL(fileURLWithPath: "/tmp/a.mp4"), name: "a", startedAt: referenceDate, bytes: 1,
            microphone: entry.microphone, systemAudio: entry.systemAudio, endNote: entry.endNote
        )
        #expect(item.notices == [
            try #require(RecordedAudio.notAllowed.sentence(for: .system)), try #require(RecordedAudio.mostlyLost.sentence(for: .microphone))
        ])
    }

    @Test func aQuietMacIsNotSaidOnARowEither() {
        let item = ScreenRecordingItem(
            file: URL(fileURLWithPath: "/tmp/a.mp4"), name: "a", startedAt: referenceDate, bytes: 1,
            microphone: .recorded, systemAudio: .nothingArrived
        )
        #expect(item.notices.isEmpty)
    }

    @Test func theRowAndTheBannerSayTheSameThing() {
        let outcome = ScreenRecordingOutcome(result: result(reason: .windowClosed, microphone: .notAllowed), subject: "Safari", endedByItself: true)
        #expect(outcome.rowNote == outcome.notification?.body)
    }

    @Test func nothingIsBannerWorthyDuringAMeeting() {
        #expect(!NotificationPolicy(meetingIsLive: true).postsRecordingEnd)
        #expect(NotificationPolicy(meetingIsLive: false).postsRecordingEnd)
    }

    // MARK: The meeting's record

    private let folder = MeetingFolder(url: URL(fileURLWithPath: "/tmp/Meetings/2026-11-28 1400 Review", isDirectory: true))

    @Test func theMeetingRecordsTheFileByARelativePathAndWhatWasHeard() throws {
        let file = folder.recordingsDirectory.appendingPathComponent("2026-11-28 1430 Safari.mp4")
        let outcome = ScreenRecordingOutcome(result: result(file: file, microphone: .notAllowed), subject: "Safari", endedByItself: false)
        let entry = try #require(outcome.meetingEntry(startedAt: referenceDate, in: folder))
        #expect(entry.file == "recordings/2026-11-28 1430 Safari.mp4")
        #expect(entry.subject == "Safari")
        #expect(entry.startedAt == referenceDate)
        #expect(entry.durationSeconds == 134)
        #expect(entry.bytes == 9_000_000)
        #expect(entry.microphone == .notAllowed)
        #expect(entry.systemAudio == .recorded)
        #expect(entry.endNote == nil)
    }

    @Test func aRecordingThatEndedEarlyKeepsWhyInTheMeetingsRecord() throws {
        let file = folder.recordingsDirectory.appendingPathComponent("a.mp4")
        let outcome = ScreenRecordingOutcome(result: result(file: file, reason: .windowClosed), subject: "Safari", endedByItself: true)
        #expect(outcome.meetingEntry(startedAt: referenceDate, in: folder)?.endNote == ScreenRecordingEndReason.windowClosed.sentence)
    }

    @Test func aFileThatIsNotInTheMeetingsRecordingsFolderIsNotRecordedAsTheMeetings() {
        let elsewhere = URL(fileURLWithPath: "/tmp/Movies/TaskBar Recordings/a.mp4")
        let outcome = ScreenRecordingOutcome(result: result(file: elsewhere), subject: "Safari", endedByItself: false)
        #expect(outcome.meetingEntry(startedAt: referenceDate, in: folder) == nil)
        #expect(ScreenRecordingOutcome(result: result(file: nil), subject: "Safari", endedByItself: false)
            .meetingEntry(startedAt: referenceDate, in: folder) == nil)
    }
}

@Suite("Screen recording: what a meeting remembers")
struct MeetingScreenRecordingDocumentTests {
    private func decode(_ json: String) throws -> Meeting {
        try JSONFileStore<Meeting>.makeDecoder().decode(Meeting.self, from: Data(json.utf8))
    }

    @Test func aMeetingFromBeforeScreenRecordingHasNone() throws {
        let meeting = try decode(#"{"id":"11111111-2222-3333-4444-555555555555"}"#)
        #expect(meeting.screenRecordings.isEmpty)
    }

    @Test func theEntriesSurviveASaveAndALoad() throws {
        let entry = MeetingScreenRecording(
            file: "recordings/a.mp4", subject: "Built-in Display", startedAt: referenceDate, durationSeconds: 61.5,
            bytes: 4_200_000, microphone: .recorded, systemAudio: .nothingArrived, endNote: "The window was closed."
        )
        let data = try JSONFileStore<Meeting>.makeEncoder().encode(Meeting(screenRecordings: [entry]))
        let loaded = try JSONFileStore<Meeting>.makeDecoder().decode(Meeting.self, from: data)
        #expect(loaded.screenRecordings == [entry])
    }

    @Test func anEntryWithMissingOrUnreadableFieldsStillLoadsWithDefaults() throws {
        let json = """
        {"id":"11111111-2222-3333-4444-555555555555","screenRecordings":[
          {"file":"recordings/a.mp4","microphone":"teleporting","bytes":"many"},
          {}
        ]}
        """
        let meeting = try decode(json)
        #expect(meeting.screenRecordings.count == 2)
        #expect(meeting.screenRecordings[0].file == "recordings/a.mp4")
        #expect(meeting.screenRecordings[0].microphone == .notRequested)
        #expect(meeting.screenRecordings[0].bytes == 0)
        #expect(meeting.screenRecordings[1].file == "")
    }

    @Test func soundThatWasMostlyLostIsKeptInTheDocumentAndReadBack() throws {
        let entry = MeetingScreenRecording(
            file: "recordings/a.mp4", subject: "Safari", startedAt: referenceDate, durationSeconds: 1, bytes: 1,
            microphone: .mostlyLost, systemAudio: .recorded
        )
        let data = try JSONFileStore<Meeting>.makeEncoder().encode(Meeting(screenRecordings: [entry]))
        #expect(String(decoding: data, as: UTF8.self).contains("mostlyLost"))
        let loaded = try JSONFileStore<Meeting>.makeDecoder().decode(Meeting.self, from: data)
        #expect(loaded.screenRecordings.first?.microphone == .mostlyLost)
        #expect(MeetingRecordedSound(.mostlyLost) == .mostlyLost)
        #expect(MeetingRecordedSound.mostlyLost.audio == .mostlyLost)
    }

    @Test func everySoundTheEngineReportsHasAnEquivalentInTheDocumentAndBack() {
        for audio in [RecordedAudio.notRequested, .recorded, .notAllowed, .nothingArrived, .mostlyLost] {
            #expect(MeetingRecordedSound(audio).audio == audio)
        }
    }

    @Test func aMeetingWithARecordingIsNeverDiscardedForBeingShortAndSilent() {
        #expect(RecordingVerdict.decide(duration: 5, wordCount: 0, answerCount: 0, screenshotCount: 0) == .discard)
        let verdict = RecordingVerdict.decide(duration: 5, wordCount: 0, answerCount: 0, screenshotCount: 0, screenRecordingCount: 1)
        #expect(verdict == .keep(hasTranscript: false, isShort: true))
        #expect(verdict.toast != nil)
    }

    @Test func deletingAMeetingSaysItsRecordingsGoWithIt() {
        #expect(!ScreenRecordingLabels.deleteMeetingHelp(screenRecordings: 0).contains("recording"))
        #expect(ScreenRecordingLabels.deleteMeetingHelp(screenRecordings: 1).contains("screen recording"))
        #expect(ScreenRecordingLabels.deleteMeetingHelp(screenRecordings: 3).contains("3 screen recordings"))
    }

    @Test func onceItIsInTheTrashTheMeetingSaysItsRecordingsWentWithIt() {
        #expect(ScreenRecordingLabels.meetingMovedToTrash(screenRecordings: 0) == "Moved to the Trash")
        #expect(ScreenRecordingLabels.meetingMovedToTrash(screenRecordings: 1).contains("screen recording"))
        #expect(ScreenRecordingLabels.meetingMovedToTrash(screenRecordings: 2).contains("2 screen recordings"))
    }

    @Test func aMeetingsRecordingsFolderIsMadePrivateOnlyWhenThereIsOne() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = MeetingStore(root: temp.url.appendingPathComponent("Meetings", isDirectory: true))
        let folder = try store.createMeeting(Meeting(title: "Review"))
        #expect(!FileManager.default.fileExists(atPath: folder.recordingsDirectory.path))

        let directory = try store.prepareRecordingsDirectory(of: folder)
        #expect(directory == folder.recordingsDirectory)
        let mode = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }

    @Test func aRecordingThatEndsAfterItsMeetingWasDeletedDoesNotBringTheFolderBack() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let store = MeetingStore(root: temp.url.appendingPathComponent("Meetings", isDirectory: true))
        let folder = try store.createMeeting(Meeting(title: "Review"))
        try FileManager.default.removeItem(at: folder.url)
        #expect(throws: MeetingStoreError.self) { try store.prepareRecordingsDirectory(of: folder) }
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
    }
}

@Suite("Screen recording: where recordings are saved")
struct RecordingPathsTests {
    private let home = FileManager.default.homeDirectoryForCurrentUser

    @Test func recordingsLiveInTheMoviesFolderByDefault() {
        let paths = AppPaths.live(environment: [:])
        #expect(paths.recordingsDirectory == home.appendingPathComponent("Movies/TaskBar Recordings", isDirectory: true))
    }

    @Test func aCustomDataFolderKeepsRecordingsInsideIt() {
        let paths = AppPaths.live(environment: ["TASKBAR_DATA_DIR": "/tmp/taskbar-playground"])
        #expect(paths.recordingsDirectory.path == "/tmp/taskbar-playground/Recordings")
    }

    @Test func theRecordingsVariableOverridesEverythingElse() {
        let paths = AppPaths.live(environment: [
            "TASKBAR_RECORDINGS_DIR": "/tmp/elsewhere", "TASKBAR_DATA_DIR": "/tmp/taskbar-playground"
        ])
        #expect(paths.recordingsDirectory.path == "/tmp/elsewhere")
        #expect(paths.meetingsDirectory.path == "/tmp/taskbar-playground/Meetings")
    }

    @Test func aTildeIsExpandedAndAnEmptyVariableIsIgnored() {
        #expect(AppPaths.live(environment: ["TASKBAR_RECORDINGS_DIR": "~/Clips"]).recordingsDirectory.path
            == home.appendingPathComponent("Clips").path)
        #expect(AppPaths.live(environment: ["TASKBAR_RECORDINGS_DIR": ""]).recordingsDirectory
            == home.appendingPathComponent("Movies/TaskBar Recordings", isDirectory: true))
    }

    @Test func pathsBuiltByHandKeepRecordingsInTheirScratchFolder() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        #expect(temp.paths.recordingsDirectory.path.hasPrefix(temp.url.path))
        #expect(temp.paths.recordingsDirectory.lastPathComponent == "Recordings")
    }
}

@Suite("Screen recording: what Settings stores")
struct ScreenRecordingPreferencesTests {
    @Test func theDefaultsAreWhatTheRecorderIsTunedFor() {
        let preferences = ScreenRecordingPreferences()
        #expect(preferences.codec == .h264)
        #expect(preferences.detail == .sharp)
        #expect(preferences.framesPerSecond == 30)
        #expect(preferences.showsCursor)
        #expect(!preferences.includesOwnWindows)
        #expect(preferences.revealsInFinder)
    }

    @Test func onlyFifteenThirtyAndSixtyAreFrameRatesAndAnythingElseIsTheDefault() {
        #expect(ScreenRecordingPreferences.frameRates == [15, 30, 60])
        #expect(ScreenRecordingPreferences.frameRate(from: 15) == 15)
        #expect(ScreenRecordingPreferences.frameRate(from: 30) == 30)
        #expect(ScreenRecordingPreferences.frameRate(from: 60) == 60)
        for odd in [0, -1, 24, 45, 120, 9_999] {
            #expect(ScreenRecordingPreferences.frameRate(from: odd) == 30)
        }
        #expect(ScreenRecordingPreferences(framesPerSecond: 144).framesPerSecond == 30)
    }

    @Test func theRecorderIsGivenTheChoicesAndTheTwoSoundsThePickerEndedWith() {
        let preferences = ScreenRecordingPreferences(
            codec: .hevc, detail: .compact, framesPerSecond: 60, showsCursor: false, includesOwnWindows: true
        )
        let options = preferences.options(capturesMicrophone: false, capturesSystemAudio: true)
        #expect(options.codec == .hevc)
        #expect(options.detail == .compact)
        #expect(options.framesPerSecond == 60)
        #expect(!options.showsCursor)
        #expect(options.includesOwnWindows)
        #expect(!options.capturesMicrophone)
        #expect(options.capturesSystemAudio)
    }

    @Test func thePickersMemoryIsKeptAsStoredDataAndComesBackTheSame() throws {
        let memory = CaptureSelection.Memory(
            mode: .region, region: .init(displayID: 2, rect: CGRect(x: 10, y: 20, width: 640, height: 360))
        )
        let data = try #require(memory.storedData)
        #expect(CaptureSelection.Memory(storedData: data) == memory)
    }

    @Test func memoryThatCannotBeReadIsForgottenAndThePickerStartsOnItsFirstChoice() {
        #expect(CaptureSelection.Memory(storedData: nil) == CaptureSelection.Memory())
        #expect(CaptureSelection.Memory(storedData: Data("not json".utf8)) == CaptureSelection.Memory())
        #expect(CaptureSelection.Memory(storedData: Data(#"{"mode":"hologram"}"#.utf8)) == CaptureSelection.Memory())
    }

    @Test func aFolderOfAMeetingThatCannotBeUsedIsNotSaidAsOneThePersonChose() {
        let own = ScreenRecordingProblem(failure: .destinationNotWritable)
        #expect(own.message.contains("folder"))
        let meetings = ScreenRecordingProblem(failure: .destinationNotWritable, savedWithMeeting: true)
        #expect(meetings == .meetingFolderUnusable)
        #expect(meetings.message.contains("meeting"))
        #expect(!meetings.message.contains("Check"))
        #expect(!meetings.offersPrivacySettings)
        // Everything else is said the same, with a meeting or without.
        #expect(ScreenRecordingProblem(failure: .diskTooFull, savedWithMeeting: true) == ScreenRecordingProblem(failure: .diskTooFull))
        #expect(ScreenRecordingProblem(failure: .notPermitted, savedWithMeeting: true).offersPrivacySettings)
    }

    @Test func theRecoveryNoticeNamesTheListOnlyWhenTheTabThatHoldsItIsOn() {
        let withTab = ScreenRecordingLabels.recoveryNotice(recovered: 1, listIsReachable: true)
        #expect(withTab.contains("Meetings > Screen recordings"))
        let withoutTab = ScreenRecordingLabels.recoveryNotice(recovered: 1, listIsReachable: false)
        #expect(!withoutTab.contains("Meetings"))
        #expect(withoutTab.contains("recordings folder"))
        let several = ScreenRecordingLabels.recoveryNotice(recovered: 2, listIsReachable: false)
        #expect(several.contains("2 recordings"))
        #expect(several.contains("Find them"))
        #expect(ScreenRecordingLabels.recoveryNotice(recovered: 1, listIsReachable: true).contains("Find it"))
    }

    @Test func aFailureToStartBecomesANoticeThatOffersPrivacySettingsOnlyForThePermission() {
        let denied = ScreenRecordingProblem(failure: .notPermitted)
        #expect(denied.offersPrivacySettings)
        #expect(denied.message.contains("reopen"))
        for other in [ScreenRecordingFailure.diskTooFull, .destinationNotWritable, .captureFailed("x"), .targetGone(.display(id: 1))] {
            let problem = ScreenRecordingProblem(failure: other)
            #expect(!problem.offersPrivacySettings)
            #expect(problem.message == other.sentence)
        }
    }
}
