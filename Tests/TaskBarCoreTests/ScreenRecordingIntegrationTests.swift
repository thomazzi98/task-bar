import CoreGraphics
import Foundation
import Testing
@testable import TaskBarCore

private func result(
    file: URL? = URL(fileURLWithPath: "/tmp/a/2026-11-28 1430 Safari.mp4"),
    reason: ScreenRecordingEndReason = .stoppedByPerson,
    microphone: RecordedAudio = .recorded,
    systemAudio: RecordedAudio = .recorded,
    isMovie: Bool = false
) -> ScreenRecordingResult {
    ScreenRecordingResult(
        file: file, duration: 134, bytes: 9_000_000, size: RecordingPixelSize(width: 1920, height: 1080),
        systemAudio: systemAudio, microphone: microphone, reason: reason, isMovieInsteadOfMP4: isMovie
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
        #expect(outcome.notices.count == 1)
        #expect(outcome.notices.first?.contains("microphone") == true)
        #expect(outcome.notices.first?.contains("Microphone") == true)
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
        #expect(outcome.notices.count == 1)
        #expect(!outcome.notices.joined().contains("saved"))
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

    @Test func onlyThirtyAndSixtyAreFrameRatesAndAnythingElseIsTheDefault() {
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
