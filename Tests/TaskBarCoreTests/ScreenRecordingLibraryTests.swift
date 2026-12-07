import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: the list of recordings")
struct ScreenRecordingLibraryTests {
    private func write(_ name: String, in folder: URL, bytes: Int = 10, modified: Date? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data(count: bytes).write(to: url)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    private func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text) ?? .distantPast
    }

    @Test func theRecordingsFolderListsFinishedFilesNewestFirstByTheTimeInTheirName() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        _ = try write("2026-11-26 0900 Display.mp4", in: temp.url)
        _ = try write("2026-11-28 1430 Safari.mp4", in: temp.url)
        _ = try write("2026-11-27 1015 Region.mp4", in: temp.url)

        let items = ScreenRecordingLibrary.recordings(inFolder: temp.url)
        #expect(items.map(\.name) == ["2026-11-28 1430 Safari", "2026-11-27 1015 Region", "2026-11-26 0900 Display"])
        #expect(items.first?.startedAt == date("2026-11-28 14:30"))
        #expect(items.allSatisfy { $0.owner == nil && !$0.isMissing && $0.bytes == 10 })
    }

    @Test func aFileThatIsStillBeingWrittenOrWasCutShortIsNotARecordingYet() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        _ = try write("2026-11-28 1430 Safari.mp4", in: temp.url)
        // What a recording in progress and an interrupted conversion leave beside it.
        _ = try write("2026-11-28 1500 Display.recording.mov", in: temp.url)
        _ = try write("2026-11-28 1500 Display.recording.mp4", in: temp.url)
        _ = try write(".DS_Store", in: temp.url)
        _ = try write("notes.txt", in: temp.url)

        #expect(ScreenRecordingLibrary.recordings(inFolder: temp.url).map(\.name) == ["2026-11-28 1430 Safari"])
    }

    @Test func aMovieKeptBecauseTheMP4CouldNotBeMadeIsListedToo() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        _ = try write("2026-11-28 1430 Safari.mov", in: temp.url)
        #expect(ScreenRecordingLibrary.recordings(inFolder: temp.url).count == 1)
    }

    @Test func aFolderThatDoesNotExistHasNoRecordings() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        #expect(ScreenRecordingLibrary.recordings(inFolder: temp.url.appendingPathComponent("nope")).isEmpty)
    }

    @Test func aFileWithoutTheTimeInItsNameIsDatedByWhenItWasLastWritten() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        _ = try write("Demo for Ana.mp4", in: temp.url, modified: when)
        #expect(ScreenRecordingLibrary.recordings(inFolder: temp.url).first?.startedAt == when)
    }

    @Test func theTimeIsReadOnlyFromANameThatReallyStartsWithIt() {
        #expect(ScreenRecordingLibrary.startDate(ofFileNamed: "2026-11-28 1430 Safari") != nil)
        #expect(ScreenRecordingLibrary.startDate(ofFileNamed: "2026-11-28 1430") != nil)
        #expect(ScreenRecordingLibrary.startDate(ofFileNamed: "2026-11-28 1430Safari") == nil)
        #expect(ScreenRecordingLibrary.startDate(ofFileNamed: "Demo for Ana") == nil)
        #expect(ScreenRecordingLibrary.startDate(ofFileNamed: "2026-13-45 2599 Safari") == nil)
    }

    // MARK: Meetings

    private func meetingFolder(in root: URL, _ meeting: Meeting) throws -> MeetingFolder {
        try MeetingStore(root: root).createMeeting(meeting)
    }

    @Test func aMeetingsDocumentGivesItsRecordingTheMeetingForAnOwner() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        var meeting = Meeting(title: "Design review", startedAt: date("2026-11-28 14:00"))
        let folder = try meetingFolder(in: temp.url, meeting)
        _ = try write("2026-11-28 1430 Safari.mp4", in: folder.recordingsDirectory, bytes: 2_000)
        meeting.screenRecordings = [MeetingScreenRecording(
            file: "recordings/2026-11-28 1430 Safari.mp4", subject: "Safari", startedAt: date("2026-11-28 14:30"),
            durationSeconds: 754, bytes: 1_999, microphone: .recorded, systemAudio: .recorded, offsetSeconds: 312
        )]

        let items = ScreenRecordingLibrary.recordings(of: meeting, in: folder)
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.owner == ScreenRecordingOwner(folderName: folder.name, title: "Design review"))
        #expect(item.duration == 754)
        // Where the video begins on the transcript is kept, and the meeting's row can say it.
        #expect(item.offsetSeconds == 312)
        #expect(item.detailLine(duration: item.duration, showsOffset: true).hasPrefix("from 5:12"))
        #expect(!item.detailLine(duration: item.duration).contains("from"))
        // The file on disk is the truth about its size.
        #expect(item.bytes == 2_000)
        #expect(!item.isMissing)
        #expect(item.microphone == .recorded)
    }

    @Test func aRecordingWhoseFileIsGoneIsShownAsMissingAndNotDropped() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        var meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        meeting.screenRecordings = [MeetingScreenRecording(
            file: "recordings/gone.mp4", subject: "Display", startedAt: referenceDate, durationSeconds: 60, bytes: 5_000
        )]

        let item = try #require(ScreenRecordingLibrary.recordings(of: meeting, in: folder).first)
        #expect(item.isMissing)
        #expect(item.bytes == 5_000)
        #expect(item.detailLine(duration: item.duration).contains(ScreenRecordingLabels.missingFile))
    }

    @Test func aFinishedFileTheDocumentDoesNotKnowIsListedWithWhatItsNameSays() throws {
        // A recording the last run left unfinished, and finished at the next launch.
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        _ = try write("2026-11-28 1430 Safari.mp4", in: folder.recordingsDirectory)
        _ = try write("2026-11-28 1500 Display.recording.mov", in: folder.recordingsDirectory)

        let items = ScreenRecordingLibrary.recordings(of: meeting, in: folder)
        #expect(items.map(\.name) == ["2026-11-28 1430 Safari"])
        #expect(items.first?.owner?.folderName == folder.name)
        #expect(items.first?.microphone == nil)
    }

    @Test func aFileIsNotListedTwiceWhenTheDocumentAlsoNamesIt() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        var meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        _ = try write("a.mp4", in: folder.recordingsDirectory)
        meeting.screenRecordings = [MeetingScreenRecording(
            file: "recordings/a.mp4", subject: "Display", startedAt: referenceDate, durationSeconds: 5, bytes: 10
        )]
        #expect(ScreenRecordingLibrary.recordings(of: meeting, in: folder).count == 1)
    }

    @Test func aPathInTheDocumentThatLeadsOutOfTheMeetingsFolderIsIgnored() throws {
        // meeting.json can be edited by anyone, and a row has Open and Delete.
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        var meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        _ = try write("secret.mp4", in: temp.url)
        meeting.screenRecordings = ["../secret.mp4", "../../secret.mp4", "/etc/hosts", "", "recordings/../../secret.mp4"].map {
            MeetingScreenRecording(file: $0, subject: "x", startedAt: referenceDate, durationSeconds: 1, bytes: 1)
        }
        #expect(ScreenRecordingLibrary.recordings(of: meeting, in: folder).isEmpty)
    }

    @Test func aDocumentCannotMakeAnotherFileOfTheMeetingShowAsARecording() throws {
        // Open, Copy and Delete act on what a row names: it must be a recording in recordings/, and no more.
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        var meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        _ = try write("transcript copy.mp4", in: folder.url)
        try Data("#!/bin/sh\n".utf8).write(to: folder.launcherFile)
        try FileManager.default.createDirectory(at: folder.recordingsDirectory, withIntermediateDirectories: true)
        _ = try write("notes.txt", in: folder.recordingsDirectory)
        _ = try write("a.recording.mov", in: folder.recordingsDirectory)
        _ = try write("a.recording.mp4", in: folder.recordingsDirectory)
        try FileManager.default.createDirectory(at: folder.recordingsDirectory.appendingPathComponent("folder.mp4"), withIntermediateDirectories: true)
        _ = try write("deep.mp4", in: folder.recordingsDirectory.appendingPathComponent("sub", isDirectory: true))
        meeting.screenRecordings = [
            "transcript.md", "meeting.json", "Open in Claude Code.command", "transcript copy.mp4",
            "recordings/../transcript.md", "recordings/notes.txt", "recordings/a.recording.mov", "recordings/a.recording.mp4",
            "recordings/folder.mp4", "recordings/sub/deep.mp4", "recordings"
        ].map { MeetingScreenRecording(file: $0, subject: "x", startedAt: referenceDate, durationSeconds: 1, bytes: 1) }

        #expect(ScreenRecordingLibrary.recordings(of: meeting, in: folder).isEmpty)
    }

    @Test func aSymbolicLinkInTheMeetingsRecordingsFolderIsNotARecording() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        var meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        let outside = try write("private.mp4", in: temp.url.appendingPathComponent("elsewhere", isDirectory: true))
        try FileManager.default.createDirectory(at: folder.recordingsDirectory, withIntermediateDirectories: true)
        let link = folder.recordingsDirectory.appendingPathComponent("2026-11-28 1430 Link.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let dangling = folder.recordingsDirectory.appendingPathComponent("gone.mp4")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: temp.url.appendingPathComponent("nothing.mp4"))
        meeting.screenRecordings = ["recordings/2026-11-28 1430 Link.mp4", "recordings/gone.mp4"].map {
            MeetingScreenRecording(file: $0, subject: "x", startedAt: referenceDate, durationSeconds: 1, bytes: 1)
        }

        // Neither named by the document nor found by the folder scan, and nothing can act on them.
        #expect(ScreenRecordingLibrary.recordings(of: meeting, in: folder).isEmpty)
        #expect(!ScreenRecordingLibrary.isRecordingFile(link))
        #expect(!ScreenRecordingLibrary.isRecordingFile(dangling))
    }

    @Test func aRecordingsFolderThatIsItselfALinkIsNotListedForTheMeeting() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        let elsewhere = temp.url.appendingPathComponent("elsewhere", isDirectory: true)
        _ = try write("2026-11-28 1430 Safari.mp4", in: elsewhere)
        try FileManager.default.createSymbolicLink(at: folder.recordingsDirectory, withDestinationURL: elsewhere)

        #expect(ScreenRecordingLibrary.recordings(of: meeting, in: folder).isEmpty)
        var documented = meeting
        documented.screenRecordings = [MeetingScreenRecording(
            file: "recordings/2026-11-28 1430 Safari.mp4", subject: "x", startedAt: referenceDate, durationSeconds: 1, bytes: 1
        )]
        #expect(ScreenRecordingLibrary.recordings(of: documented, in: folder).isEmpty)
    }

    @Test func aLinkInTheRecordingsFolderIsNotListedEither() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let own = temp.url.appendingPathComponent("Recordings", isDirectory: true)
        _ = try write("2026-11-28 1430 Real.mp4", in: own)
        let outside = try write("private.mp4", in: temp.url)
        try FileManager.default.createSymbolicLink(at: own.appendingPathComponent("2026-11-28 1500 Link.mp4"), withDestinationURL: outside)

        #expect(ScreenRecordingLibrary.recordings(inFolder: own).map(\.name) == ["2026-11-28 1430 Real"])
    }

    @Test func onlyAFinishedRegularFileIsOneToOpenCopyOrDelete() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let file = try write("2026-11-28 1430 Safari.mp4", in: temp.url)
        #expect(ScreenRecordingLibrary.isRecordingFile(file))
        #expect(ScreenRecordingLibrary.isRecordingFile(try write("kept.mov", in: temp.url)))
        #expect(!ScreenRecordingLibrary.isRecordingFile(try write("notes.txt", in: temp.url)))
        #expect(!ScreenRecordingLibrary.isRecordingFile(try write("a.recording.mov", in: temp.url)))
        #expect(!ScreenRecordingLibrary.isRecordingFile(temp.url))
        #expect(!ScreenRecordingLibrary.isRecordingFile(temp.url.appendingPathComponent("missing.mp4")))
    }

    // MARK: A meeting that holds a recording

    @Test func aMeetingFolderHoldsARecordingInEveryStateItCanBeIn() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        #expect(MeetingRecordingsHeld.count(of: meeting, in: folder) == 0)

        // Still being written, or being finished, or left for the next launch.
        let partial = try write("2026-11-28 1430 Safari.recording.mov", in: folder.recordingsDirectory)
        #expect(MeetingRecordingsHeld.count(of: meeting, in: folder) == 1)
        try FileManager.default.removeItem(at: partial)
        _ = try write("2026-11-28 1430 Safari.recording.mp4", in: folder.recordingsDirectory)
        #expect(MeetingRecordingsHeld.count(of: meeting, in: folder) == 1)
        // Finished, but not yet in the document.
        _ = try write("2026-11-28 1500 Display.mp4", in: folder.recordingsDirectory)
        #expect(MeetingRecordingsHeld.count(of: meeting, in: folder) == 2)
    }

    @Test func aRecordingTheDocumentNamesCountsEvenWhenItsFileIsGone() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        var meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        meeting.screenRecordings = [MeetingScreenRecording(
            file: "recordings/a.mp4", subject: "x", startedAt: referenceDate, durationSeconds: 1, bytes: 1
        )]
        #expect(MeetingRecordingsHeld.count(of: meeting, in: folder) == 1)
    }

    @Test func aMeetingWhoseFolderHoldsAFileOfAnyKindIsNeverDiscardedForBeingShortAndSilent() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        func verdict() -> RecordingVerdict {
            RecordingVerdict.decide(
                duration: 5, wordCount: 0, answerCount: 0, screenshotCount: 0,
                screenRecordingCount: MeetingRecordingsHeld.count(of: meeting, in: folder)
            )
        }
        #expect(verdict() == .discard)
        _ = try write("2026-11-28 1430 Safari.recording.mov", in: folder.recordingsDirectory)
        #expect(verdict() != .discard)
    }

    @Test func aHiddenFileOrAnEmptyRecordingsFolderIsNotARecording() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        try FileManager.default.createDirectory(at: folder.recordingsDirectory, withIntermediateDirectories: true)
        #expect(MeetingRecordingsHeld.filesCount(in: folder) == 0)
        _ = try write(".DS_Store", in: folder.recordingsDirectory)
        #expect(MeetingRecordingsHeld.filesCount(in: folder) == 0)
    }

    // MARK: Everything

    @Test func theListMergesBothKindsNewestFirstAndSaysWhichBelongToMeetings() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let own = temp.url.appendingPathComponent("Recordings", isDirectory: true)
        let meetings = temp.url.appendingPathComponent("Meetings", isDirectory: true)
        _ = try write("2026-11-26 0900 Display.mp4", in: own)
        _ = try write("2026-11-28 1000 Region.mp4", in: own)

        var review = Meeting(title: "Design review", startedAt: date("2026-11-27 14:00"))
        let folder = try meetingFolder(in: meetings, review)
        _ = try write("2026-11-27 1430 Safari.mp4", in: folder.recordingsDirectory)
        review.screenRecordings = [MeetingScreenRecording(
            file: "recordings/2026-11-27 1430 Safari.mp4", subject: "Safari", startedAt: date("2026-11-27 14:30"),
            durationSeconds: 300, bytes: 10
        )]
        try MeetingStore(root: meetings).save(review, in: folder)

        let items = ScreenRecordingLibrary.load(recordingsFolder: own, meetingsRoot: meetings)
        #expect(items.map(\.name) == ["2026-11-28 1000 Region", "2026-11-27 1430 Safari", "2026-11-26 0900 Display"])
        #expect(items.map { $0.owner?.title } == [nil, "Design review", nil])
    }

    @Test func aMeetingWithoutRecordingsAddsNothingAndANoRecordingsAtAllIsAnEmptyList() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let meetings = temp.url.appendingPathComponent("Meetings", isDirectory: true)
        _ = try meetingFolder(in: meetings, Meeting(title: "Review"))
        #expect(ScreenRecordingLibrary.load(recordingsFolder: temp.url.appendingPathComponent("none"), meetingsRoot: meetings).isEmpty)
    }

    @Test func aTieInTimeIsOrderedByNameSoTheListDoesNotShuffle() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        _ = try write("2026-11-28 1430 A.mp4", in: temp.url)
        _ = try write("2026-11-28 1430 B.mp4", in: temp.url)
        let first = ScreenRecordingLibrary.recordings(inFolder: temp.url).map(\.name)
        let second = ScreenRecordingLibrary.recordings(inFolder: temp.url).map(\.name)
        #expect(first == second)
        #expect(first == ["2026-11-28 1430 B", "2026-11-28 1430 A"])
    }

    // MARK: Trash and launch

    @Test func aRecordingThatWentToTheTrashIsForgottenByItsMeetingAndNothingElseIs() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        var meeting = Meeting(title: "Review")
        let folder = try meetingFolder(in: temp.url, meeting)
        func entry(_ name: String) -> MeetingScreenRecording {
            MeetingScreenRecording(file: "recordings/\(name)", subject: "x", startedAt: referenceDate, durationSeconds: 1, bytes: 1)
        }
        meeting.screenRecordings = [entry("a.mp4"), entry("b.mp4")]

        let removed = meeting.removeScreenRecording(at: folder.recordingsDirectory.appendingPathComponent("a.mp4"), in: folder)
        #expect(removed)
        #expect(meeting.screenRecordings.map(\.file) == ["recordings/b.mp4"])
        let again = meeting.removeScreenRecording(at: folder.recordingsDirectory.appendingPathComponent("a.mp4"), in: folder)
        let elsewhere = meeting.removeScreenRecording(at: temp.url.appendingPathComponent("b.mp4"), in: folder)
        #expect(!again)
        #expect(!elsewhere)
        #expect(meeting.screenRecordings.count == 1)
    }

    @Test func onlyAFolderWithAnUnfinishedRecordingNeedsFinishingAtLaunch() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let own = temp.url.appendingPathComponent("Recordings", isDirectory: true)
        let meetings = temp.url.appendingPathComponent("Meetings", isDirectory: true)
        _ = try write("2026-11-28 1430 Safari.mp4", in: own)

        let clean = try meetingFolder(in: meetings, Meeting(title: "Clean"))
        _ = try write("2026-11-28 1430 Display.mp4", in: clean.recordingsDirectory)
        let crashed = try meetingFolder(in: meetings, Meeting(title: "Crashed"))
        _ = try write("2026-11-28 1500 Display.recording.mov", in: crashed.recordingsDirectory)
        _ = try meetingFolder(in: meetings, Meeting(title: "No recordings"))

        // The temporary folder is reached through a link, so paths are compared as the file system names them.
        func names(_ folders: [URL]) -> Set<String> { Set(folders.map { $0.resolvingSymlinksInPath().path }) }
        let crashedPath = crashed.recordingsDirectory.resolvingSymlinksInPath().path
        #expect(names(ScreenRecordingLibrary.foldersNeedingRecovery(recordingsFolder: own, meetingsRoot: meetings)) == [crashedPath])

        _ = try write("2026-11-28 1600 Region.recording.mov", in: own)
        let found = ScreenRecordingLibrary.foldersNeedingRecovery(recordingsFolder: own, meetingsRoot: meetings)
        #expect(names(found) == [own.resolvingSymlinksInPath().path, crashedPath])
    }

    @Test func aConversionCutShortCountsAsUnfinishedToo() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        _ = try write("2026-11-28 1600 Region.recording.mp4", in: temp.url)
        let found = ScreenRecordingLibrary.foldersNeedingRecovery(
            recordingsFolder: temp.url, meetingsRoot: temp.url.appendingPathComponent("none")
        )
        #expect(found.map(\.path) == [temp.url.path])
    }

    @Test func noFoldersAtAllIsNothingToFinish() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        #expect(ScreenRecordingLibrary.foldersNeedingRecovery(
            recordingsFolder: temp.url.appendingPathComponent("a"), meetingsRoot: temp.url.appendingPathComponent("b")
        ).isEmpty)
    }

    // MARK: A row

    @Test func aRowSaysWhenHowLongAndHowBigAndLeavesOutTheLengthItDoesNotKnowYet() {
        let item = ScreenRecordingItem(
            file: URL(fileURLWithPath: "/tmp/a.mp4"), name: "a", startedAt: date("2026-11-28 14:30"), bytes: 143 * 1_048_576
        )
        #expect(item.detailLine(duration: 754) == "14:30 · 13 min · 143 MB")
        #expect(item.detailLine(duration: nil) == "14:30 · 143 MB")
    }
}
