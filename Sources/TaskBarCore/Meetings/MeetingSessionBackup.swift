import Foundation

/// The copy of a meeting's Claude session that is kept in its folder, and putting it back.
///
/// Claude Code removes old sessions from `~/.claude/projects` after its retention period (thirty
/// days by default), after which resuming a meeting would fail although the conversation sits in the
/// meeting's own folder (`MeetingFolder.claudeSessionDirectory`, written when the meeting ends and
/// again after its summary). Before a saved meeting is resumed, the copy goes back to where Claude
/// looks for it, unless Claude still has the session.
public enum MeetingSessionBackup {
    /// The copy of a session kept in the meeting's folder.
    public static func backupFile(sessionID: String, in folder: MeetingFolder) -> URL {
        folder.claudeSessionDirectory.appendingPathComponent("\(sessionID).jsonl")
    }

    /// Where Claude Code keeps the session of a meeting: in the project folder named after the
    /// meeting folder's real path, which is the directory its process is started in.
    public static func claudeSessionFile(sessionID: String, folder: MeetingFolder, projectsDirectory: URL) -> URL {
        TranscriptLocator(projectsDirectory: projectsDirectory)
            .expectedURL(sessionID: sessionID, cwd: physicalPath(of: folder.url))
    }

    /// The path with every symlink resolved, as a process started there sees it (`pwd -P`, and what
    /// Claude Code names its project folder after). `resolvingSymlinksInPath` is not the same: it
    /// turns `/private/var` into `/var`.
    static func physicalPath(of url: URL) -> String {
        guard let resolved = realpath(url.path, nil) else { return url.path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Puts the backup back into Claude's folder when Claude no longer has the session. Never
    /// overwrites a session Claude has, wherever it keeps it, and does nothing without a backup.
    /// Returns whether it restored one.
    @discardableResult
    public static func restoreIfMissing(
        sessionID: String?,
        folder: MeetingFolder,
        projectsDirectory: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        guard let sessionID else { return false }
        let locator = TranscriptLocator(projectsDirectory: projectsDirectory)
        if locator.transcriptURL(sessionID: sessionID, cwd: physicalPath(of: folder.url)) != nil { return false }

        let backup = backupFile(sessionID: sessionID, in: folder)
        let size = (try? fileManager.attributesOfItem(atPath: backup.path))?[.size] as? Int
        guard (size ?? 0) > 0 else { return false }

        let destination = claudeSessionFile(sessionID: sessionID, folder: folder, projectsDirectory: projectsDirectory)
        do {
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.copyItem(at: backup, to: destination)
            return true
        } catch {
            return false
        }
    }

    /// What the launcher needs to do the same from a shell: the folder as it was when the script was
    /// made, where Claude keeps the session, and the copy relative to the folder.
    public struct LauncherRestore: Sendable, Equatable {
        public var folderPath: String
        public var sessionFile: String
        public var backupRelativePath: String
    }

    /// Nil without a session or a projects folder to put it in.
    public static func launcherRestore(sessionID: String?, folder: MeetingFolder, projectsDirectory: URL?) -> LauncherRestore? {
        guard let sessionID, UUID(uuidString: sessionID) != nil, let projectsDirectory else { return nil }
        let folderPath = physicalPath(of: folder.url)
        let backup = backupFile(sessionID: sessionID, in: folder).path
        return LauncherRestore(
            folderPath: folderPath,
            sessionFile: claudeSessionFile(sessionID: sessionID, folder: folder, projectsDirectory: projectsDirectory).path,
            backupRelativePath: String(backup.dropFirst(folder.url.path.count + 1))
        )
    }
}
