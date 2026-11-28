import Foundation
import Testing
@testable import TaskBarCore

@Suite("Putting a meeting's Claude session back")
struct MeetingSessionBackupTests {
    private let sessionID = "6F9619FF-8B86-D011-B42D-00CF4FC964FF".lowercased()
    private let conversation = "{\"type\":\"user\",\"message\":\"hello\"}\n"

    private struct Fixture {
        let temp: TemporaryDirectory
        let folder: MeetingFolder
        let projects: URL
    }

    private func fixture(backup: String? = nil, sessionID: String) throws -> Fixture {
        let temp = try TemporaryDirectory()
        let store = MeetingStore(root: temp.url.appendingPathComponent("Meetings", isDirectory: true))
        var meeting = Meeting(title: "Review", startedAt: referenceDate, state: .summarized)
        meeting.agent.sessionID = sessionID
        let folder = try store.createMeeting(meeting)
        let projects = temp.url.appendingPathComponent(".claude/projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        if let backup {
            try FileManager.default.createDirectory(at: folder.claudeSessionDirectory, withIntermediateDirectories: true)
            try Data(backup.utf8).write(to: MeetingSessionBackup.backupFile(sessionID: sessionID, in: folder))
        }
        return Fixture(temp: temp, folder: folder, projects: projects)
    }

    private func restoredFile(_ fixture: Fixture) -> URL {
        MeetingSessionBackup.claudeSessionFile(sessionID: sessionID, folder: fixture.folder, projectsDirectory: fixture.projects)
    }

    // MARK: In the app

    @Test func aMissingSessionIsPutBackFromTheCopyInTheFolder() throws {
        let fixture = try fixture(backup: conversation, sessionID: sessionID)
        defer { fixture.temp.remove() }

        let restored = MeetingSessionBackup.restoreIfMissing(sessionID: sessionID, folder: fixture.folder, projectsDirectory: fixture.projects)

        #expect(restored)
        #expect(try String(contentsOf: restoredFile(fixture), encoding: .utf8) == conversation)
        // Where Claude looks for it: the project folder named after the meeting folder's real path.
        let project = restoredFile(fixture).deletingLastPathComponent().lastPathComponent
        #expect(project == TranscriptLocator.encodedProjectName(for: MeetingSessionBackup.physicalPath(of: fixture.folder.url)))
        // And resuming now finds it.
        let found = TranscriptLocator(projectsDirectory: fixture.projects)
            .transcriptURL(sessionID: sessionID, cwd: fixture.folder.url.path)
        #expect(found != nil)
    }

    @Test func aSessionClaudeStillHasIsNeverOverwritten() throws {
        let fixture = try fixture(backup: conversation, sessionID: sessionID)
        defer { fixture.temp.remove() }
        let existing = restoredFile(fixture)
        try FileManager.default.createDirectory(at: existing.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("newer than the copy\n".utf8).write(to: existing)

        let restored = MeetingSessionBackup.restoreIfMissing(sessionID: sessionID, folder: fixture.folder, projectsDirectory: fixture.projects)

        #expect(!restored)
        #expect(try String(contentsOf: existing, encoding: .utf8) == "newer than the copy\n")
    }

    @Test func aSessionClaudeKeepsInAnotherProjectFolderIsLeftAlone() throws {
        let fixture = try fixture(backup: conversation, sessionID: sessionID)
        defer { fixture.temp.remove() }
        // A session keeps its original project folder even after the directory changes.
        let elsewhere = fixture.projects.appendingPathComponent("-some-other-project", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data("kept\n".utf8).write(to: elsewhere.appendingPathComponent("\(sessionID).jsonl"))

        #expect(!MeetingSessionBackup.restoreIfMissing(sessionID: sessionID, folder: fixture.folder, projectsDirectory: fixture.projects))
        #expect(!FileManager.default.fileExists(atPath: restoredFile(fixture).path))
    }

    @Test func withoutACopyNothingChanges() throws {
        let fixture = try fixture(sessionID: sessionID)
        defer { fixture.temp.remove() }

        #expect(!MeetingSessionBackup.restoreIfMissing(sessionID: sessionID, folder: fixture.folder, projectsDirectory: fixture.projects))
        #expect((try FileManager.default.contentsOfDirectory(atPath: fixture.projects.path)).isEmpty)
    }

    @Test func anEmptyCopyIsNotARestorableSession() throws {
        let fixture = try fixture(backup: "", sessionID: sessionID)
        defer { fixture.temp.remove() }
        #expect(!MeetingSessionBackup.restoreIfMissing(sessionID: sessionID, folder: fixture.folder, projectsDirectory: fixture.projects))
    }

    @Test func aMeetingWithoutASessionRestoresNothing() throws {
        let fixture = try fixture(backup: conversation, sessionID: sessionID)
        defer { fixture.temp.remove() }
        #expect(!MeetingSessionBackup.restoreIfMissing(sessionID: nil, folder: fixture.folder, projectsDirectory: fixture.projects))
    }

    // MARK: In the launcher

    @Test func theLauncherCarriesTheRestoreOnlyWhenThereIsASessionAndAPlaceToPutIt() throws {
        let fixture = try fixture(backup: conversation, sessionID: sessionID)
        defer { fixture.temp.remove() }

        let restore = try #require(MeetingSessionBackup.launcherRestore(
            sessionID: sessionID, folder: fixture.folder, projectsDirectory: fixture.projects
        ))
        #expect(restore.backupRelativePath == ".taskbar/claude-session/\(sessionID).jsonl")
        #expect(restore.sessionFile == restoredFile(fixture).path)
        let script = MeetingFolderWriter.launcherScript(sessionID: sessionID, claudeExecutable: nil, restore: restore)
        #expect(script.contains("pwd -P"))
        #expect(script.contains(".taskbar/claude-session/\(sessionID).jsonl"))
        #expect(script.range(of: "cp ")!.lowerBound < script.range(of: "--resume")!.lowerBound)

        #expect(MeetingSessionBackup.launcherRestore(sessionID: nil, folder: fixture.folder, projectsDirectory: fixture.projects) == nil)
        #expect(MeetingSessionBackup.launcherRestore(sessionID: sessionID, folder: fixture.folder, projectsDirectory: nil) == nil)
        #expect(MeetingSessionBackup.launcherRestore(sessionID: "not a uuid", folder: fixture.folder, projectsDirectory: fixture.projects) == nil)
    }

    /// Runs the launcher in zsh with a stand-in for `claude` that records whether the session was
    /// there when it started, and with which arguments.
    private func runLauncher(in folder: MeetingFolder, claude: URL, log: URL, session: URL) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [folder.launcherFile.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func fakeClaude(in temp: TemporaryDirectory, watching session: URL) throws -> (claude: URL, log: URL) {
        let log = temp.url.appendingPathComponent("claude.log")
        let claude = temp.url.appendingPathComponent("claude")
        let script = """
        #!/bin/sh
        echo "args $*" >> '\(log.path)'
        if [ -f '\(session.path)' ]; then echo "session present" >> '\(log.path)'; else echo "session absent" >> '\(log.path)'; fi
        """
        try Data(script.utf8).write(to: claude)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        return (claude, log)
    }

    @Test func theLauncherPutsTheSessionBackBeforeResumingIt() throws {
        let fixture = try fixture(backup: conversation, sessionID: sessionID)
        defer { fixture.temp.remove() }
        let session = restoredFile(fixture)
        let (claude, log) = try fakeClaude(in: fixture.temp, watching: session)
        var meeting = try #require(MeetingStore(root: fixture.folder.url.deletingLastPathComponent()).load(fixture.folder))
        meeting.agent.sessionID = sessionID
        try MeetingFolderWriter.writeLauncher(for: meeting, in: fixture.folder, claudeExecutable: claude, claudeProjectsDirectory: fixture.projects)

        let lines = try runLauncher(in: fixture.folder, claude: claude, log: log, session: session)

        #expect(lines == ["args --resume \(sessionID)", "session present"])
        #expect(try String(contentsOf: session, encoding: .utf8) == conversation)
    }

    @Test func theLauncherNeverOverwritesASessionClaudeHas() throws {
        let fixture = try fixture(backup: conversation, sessionID: sessionID)
        defer { fixture.temp.remove() }
        let session = restoredFile(fixture)
        try FileManager.default.createDirectory(at: session.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("newer than the copy\n".utf8).write(to: session)
        let (claude, log) = try fakeClaude(in: fixture.temp, watching: session)
        var meeting = try #require(MeetingStore(root: fixture.folder.url.deletingLastPathComponent()).load(fixture.folder))
        meeting.agent.sessionID = sessionID
        try MeetingFolderWriter.writeLauncher(for: meeting, in: fixture.folder, claudeExecutable: claude, claudeProjectsDirectory: fixture.projects)

        _ = try runLauncher(in: fixture.folder, claude: claude, log: log, session: session)

        #expect(try String(contentsOf: session, encoding: .utf8) == "newer than the copy\n")
    }

    @Test func aMovedFolderStillResumesAsItDidBeforeAndRestoresNothing() throws {
        let fixture = try fixture(backup: conversation, sessionID: sessionID)
        defer { fixture.temp.remove() }
        let session = restoredFile(fixture)
        let (claude, log) = try fakeClaude(in: fixture.temp, watching: session)
        var meeting = try #require(MeetingStore(root: fixture.folder.url.deletingLastPathComponent()).load(fixture.folder))
        meeting.agent.sessionID = sessionID
        try MeetingFolderWriter.writeLauncher(for: meeting, in: fixture.folder, claudeExecutable: claude, claudeProjectsDirectory: fixture.projects)

        // The person moved the folder: the script is where it was, but the path it knows is not.
        let moved = MeetingFolder(url: fixture.temp.url.appendingPathComponent("Moved elsewhere", isDirectory: true))
        try FileManager.default.moveItem(at: fixture.folder.url, to: moved.url)

        let lines = try runLauncher(in: moved, claude: claude, log: log, session: session)

        #expect(lines == ["args --resume \(sessionID)", "session absent"])
        #expect((try FileManager.default.contentsOfDirectory(atPath: fixture.projects.path)).isEmpty)
    }

    @Test func theLauncherWrittenWithoutAProjectsFolderIsTheOneItAlwaysWas() throws {
        let fixture = try fixture(sessionID: sessionID)
        defer { fixture.temp.remove() }
        var meeting = try #require(MeetingStore(root: fixture.folder.url.deletingLastPathComponent()).load(fixture.folder))
        meeting.agent.sessionID = sessionID
        try MeetingFolderWriter.writeLauncher(for: meeting, in: fixture.folder, claudeExecutable: nil, claudeProjectsDirectory: nil)
        let script = try String(contentsOf: fixture.folder.launcherFile, encoding: .utf8)
        #expect(script == MeetingFolderWriter.launcherScript(sessionID: sessionID, claudeExecutable: nil))
        #expect(!script.contains("pwd -P"))
    }
}
