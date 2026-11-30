import Foundation

/// The meeting a screen recording belongs to.
public struct ScreenRecordingOwner: Equatable, Sendable {
    /// The meeting's folder name, which is also its id in the history.
    public var folderName: String
    public var title: String

    public init(folderName: String, title: String) {
        self.folderName = folderName
        self.title = title
    }
}

/// One screen recording as the list and a meeting's screen show it.
public struct ScreenRecordingItem: Identifiable, Equatable, Sendable {
    /// The file's path: a recording has no other identity.
    public var id: String { file.path }
    public var file: URL
    /// The file's name without its extension, which is what the person sees as its title.
    public var name: String
    public var startedAt: Date
    public var bytes: Int64
    /// Known for a recording a meeting's document records. For the others it is read from the file
    /// when its row is on screen.
    public var duration: TimeInterval?
    /// The document records it and the file is gone.
    public var isMissing: Bool
    /// The meeting it belongs to, or nil for one saved on its own.
    public var owner: ScreenRecordingOwner?
    /// What happened to the two sounds, for a recording a meeting's document records.
    public var microphone: MeetingRecordedSound?
    public var systemAudio: MeetingRecordedSound?
    /// What the document says about why it ended early.
    public var endNote: String?
    /// Where the video begins on the meeting's transcript, when the document says.
    public var offsetSeconds: TimeInterval?
    /// The pauses the document says were cut out of the video.
    public var pauses: [RecordedPause]

    public init(
        file: URL,
        name: String,
        startedAt: Date,
        bytes: Int64,
        duration: TimeInterval? = nil,
        isMissing: Bool = false,
        owner: ScreenRecordingOwner? = nil,
        microphone: MeetingRecordedSound? = nil,
        systemAudio: MeetingRecordedSound? = nil,
        endNote: String? = nil,
        offsetSeconds: TimeInterval? = nil,
        pauses: [RecordedPause] = []
    ) {
        self.file = file
        self.name = name
        self.startedAt = startedAt
        self.bytes = bytes
        self.duration = duration
        self.isMissing = isMissing
        self.owner = owner
        self.microphone = microphone
        self.systemAudio = systemAudio
        self.endNote = endNote
        self.offsetSeconds = offsetSeconds
        self.pauses = pauses
    }

    /// Where the video sits on its meeting's transcript, or nil when the document does not say where
    /// it begins or how long it is (a recording finished after a crash, one made before this was
    /// kept, or one with no document at all). Without it no line of the transcript can open the video.
    public var timeline: RecordingVideoTimeline? {
        RecordingVideoTimeline(offsetSeconds: offsetSeconds, duration: duration, pauses: pauses)
    }

    /// One plain sentence about the pauses, for a row, or nil when there were none.
    public var pauseSentence: String? {
        ScreenRecordingLabels.pauseSentence(count: pauses.count, seconds: pauses.reduce(0) { $0 + $1.length })
    }

    /// What a row says is not as it should be, from the document: why it ended, and the sounds that
    /// were refused, silent or mostly lost (in the engine's words). Empty for an ordinary recording.
    public var notices: [String] {
        var lines = endNote.map { [$0] } ?? []
        if let sentence = systemAudio?.audio.noticeWorthSaying(for: .system) { lines.append(sentence) }
        if let sentence = microphone?.audio.noticeWorthSaying(for: .microphone) { lines.append(sentence) }
        return lines
    }

    /// `14:30 · 12 min · 140 MB`. `duration` is what is known now, which may be later than the item.
    /// With `showsOffset`, a recording that knows where it begins on its meeting's transcript says so
    /// in place of the time of day, which the meeting already has: `from 5:12 · 12 min · 140 MB`.
    public func detailLine(duration: TimeInterval?, showsOffset: Bool = false, calendar: Calendar = .current) -> String {
        var parts = [MeetingHistory.clock(startedAt, calendar: calendar)]
        if showsOffset, let offsetSeconds { parts = ["from \(TranscriptMarkdown.timecode(offsetSeconds))"] }
        if isMissing {
            parts.append(ScreenRecordingLabels.missingFile)
        } else {
            if let duration, let length = MeetingHistory.duration(duration) { parts.append(length) }
            parts.append(Formatting.bytes(UInt64(max(bytes, 0))))
        }
        return parts.joined(separator: " · ")
    }
}

extension Meeting {
    /// Forgets the entry for the recording at `url`, which the person moved to the Trash. Returns
    /// whether the document had one.
    @discardableResult
    public mutating func removeScreenRecording(at url: URL, in folder: MeetingFolder) -> Bool {
        let before = screenRecordings.count
        let target = url.standardizedFileURL.path
        screenRecordings.removeAll { ScreenRecordingLibrary.contained($0.file, in: folder)?.path == target }
        return screenRecordings.count != before
    }
}

/// What a meeting's folder holds of screen recordings, in any state. The meeting must never be
/// thrown away as "nothing was said" while its folder holds one: a finished file, one still being
/// written or finished (`*.recording.mov`), one left for recovery, or one its document records.
public enum MeetingRecordingsHeld {
    /// How many there are. The document's entries and the folder's files overlap, so it is the larger
    /// of the two: all that matters is whether it is more than none.
    public static func count(of meeting: Meeting, in folder: MeetingFolder) -> Int {
        max(meeting.screenRecordings.count, filesCount(in: folder))
    }

    /// Anything the meeting's `recordings/` folder holds that is not hidden, in any state and with
    /// any name: what is in the person's meeting folder is not for the app to judge worth keeping.
    public static func filesCount(in folder: MeetingFolder) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.recordingsDirectory.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.count
    }
}

/// Finds every screen recording: the ones in the recordings folder, and the ones that belong to
/// meetings. The folders are the state, as for meetings: nothing is cached and nothing watches.
public enum ScreenRecordingLibrary {
    /// The extensions a recording can have: an MP4, or the QuickTime movie kept when the conversion failed.
    static let extensions: Set<String> = [ScreenRecordingFileNames.finalExtension, "mov"]

    /// Every recording, newest first: those in `recordingsFolder` and those of the `meetings`.
    public static func all(
        recordingsFolder: URL,
        meetings: [(folder: MeetingFolder, meeting: Meeting)]
    ) -> [ScreenRecordingItem] {
        var items = recordings(inFolder: recordingsFolder)
        var seen = Set(items.map(\.id))
        for (folder, meeting) in meetings {
            for item in recordings(of: meeting, in: folder) where seen.insert(item.id).inserted {
                items.append(item)
            }
        }
        return sorted(items)
    }

    /// Reads the folders. Blocking file reads, so callers run it off the main thread.
    public static func load(recordingsFolder: URL, meetingsRoot: URL) -> [ScreenRecordingItem] {
        all(recordingsFolder: recordingsFolder, meetings: MeetingStore(root: meetingsRoot).list())
    }

    /// The recordings in one folder: files that are finished recordings, which leaves out the
    /// partial ones a recording in progress or a crash leaves, and anything that is not video.
    public static func recordings(inFolder folder: URL) -> [ScreenRecordingItem] {
        sorted(files(in: folder).map { item(forFileAt: $0, owner: nil) })
    }

    /// The recordings of one meeting: those its document records, and any other finished file in
    /// its `recordings/` folder (one a crash left, or one put there by hand), which has less to say.
    public static func recordings(of meeting: Meeting, in folder: MeetingFolder) -> [ScreenRecordingItem] {
        let owner = ScreenRecordingOwner(folderName: folder.name, title: meeting.displayTitle)
        var items: [ScreenRecordingItem] = []
        for entry in meeting.screenRecordings {
            // The document can be edited by anyone, and a row has Open, Copy and Delete: only a
            // recording file that is really in the meeting's recordings/ folder is shown. A file that is
            // gone is shown as gone; anything else (another file of the meeting, a link, a folder) is not.
            guard let url = contained(entry.file, in: folder) else { continue }
            let attributes = fileAttributes(at: url)
            if attributes == nil, exists(at: url) { continue }
            items.append(ScreenRecordingItem(
                file: url,
                name: url.deletingPathExtension().lastPathComponent,
                startedAt: entry.startedAt,
                bytes: attributes?.bytes ?? entry.bytes,
                duration: entry.durationSeconds > 0 ? entry.durationSeconds : nil,
                isMissing: attributes == nil,
                owner: owner,
                microphone: entry.microphone,
                systemAudio: entry.systemAudio,
                endNote: entry.endNote,
                offsetSeconds: entry.offsetSeconds,
                pauses: entry.pauses
            ))
        }
        let known = Set(items.map(\.id))
        // A recordings/ folder that is itself a link would list whatever it points at.
        if !isSymbolicLink(folder.recordingsDirectory) {
            for url in files(in: folder.recordingsDirectory) where !known.contains(url.path) {
                items.append(item(forFileAt: url, owner: owner))
            }
        }
        return sorted(items)
    }

    /// The folders that hold a recording a crash left unfinished: the recordings folder, and the
    /// `recordings/` of any meeting. Looked at once, when the app starts, and never again.
    public static func foldersNeedingRecovery(recordingsFolder: URL, meetingsRoot: URL) -> [URL] {
        let meetingFolders = ((try? FileManager.default.contentsOfDirectory(
            at: meetingsRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []).map { MeetingFolder(url: $0).recordingsDirectory }
        return ([recordingsFolder] + meetingFolders).filter { folder in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.contains { ScreenRecordingFileNames.isPartial($0) || ScreenRecordingFileNames.isScratch($0) }
        }
    }

    /// The file a relative path of a meeting's document names, or nil when it is not a recording the
    /// meeting could have made: it must be directly in the meeting's `recordings/` folder (which must
    /// not be a link, and the file must not leave it through one), and be named like a finished
    /// recording. Whether the file is there, and what it is, is for the caller to look at.
    static func contained(_ relativePath: String, in folder: MeetingFolder) -> URL? {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/") else { return nil }
        let directory = folder.recordingsDirectory
        let url = folder.resolve(relativePath: relativePath).standardizedFileURL
        guard url.deletingLastPathComponent().path == directory.standardizedFileURL.path,
              !isSymbolicLink(directory),
              url.deletingLastPathComponent().resolvingSymlinksInPath().path == directory.resolvingSymlinksInPath().path,
              hasRecordingName(url)
        else { return nil }
        return url
    }

    /// Named like a finished recording: an MP4 or a movie, and not what a recording in progress or a
    /// conversion cut short leaves.
    static func hasRecordingName(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return extensions.contains(url.pathExtension.lowercased())
            && !ScreenRecordingFileNames.isPartial(name) && !ScreenRecordingFileNames.isScratch(name)
    }

    /// Whether `url` is a finished recording that can still be acted on: named like one, a regular
    /// file and not a link. The interface asks again just before Open, Copy and Delete, because what is
    /// on the screen is as old as the last read of the folder.
    public static func isRecordingFile(_ url: URL) -> Bool {
        hasRecordingName(url) && fileAttributes(at: url) != nil
    }

    // MARK: Files

    /// The finished recordings among a folder's files.
    private static func files(in folder: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]
        )) ?? []
        // Standardised, so a file found here and the same file named by a meeting's document are one.
        return urls.map(\.standardizedFileURL).filter { url in hasRecordingName(url) && fileAttributes(at: url) != nil }
    }

    private static func item(forFileAt url: URL, owner: ScreenRecordingOwner?) -> ScreenRecordingItem {
        let attributes = fileAttributes(at: url)
        let name = url.deletingPathExtension().lastPathComponent
        return ScreenRecordingItem(
            file: url,
            name: name,
            startedAt: startDate(ofFileNamed: name) ?? attributes?.modified ?? .distantPast,
            bytes: attributes?.bytes ?? 0,
            owner: owner
        )
    }

    /// Size and date of a regular file that is not a link, or nil for anything else, a file that is not
    /// there included.
    private static func fileAttributes(at url: URL) -> (bytes: Int64, modified: Date?)? {
        guard let values = try? url.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        ), values.isRegularFile == true, values.isSymbolicLink != true
        else { return nil }
        return (Int64(values.fileSize ?? 0), values.contentModificationDate)
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    /// Something is at `url`, a link included (without following it).
    private static func exists(at url: URL) -> Bool {
        isSymbolicLink(url) || FileManager.default.fileExists(atPath: url.path)
    }

    /// When a recording started, from the `2026-11-28 1430 Safari` the recorder names it with.
    static func startDate(ofFileNamed name: String, timeZone: TimeZone = .current) -> Date? {
        // "yyyy-MM-dd HHmm" is 15 characters, then a space and what was recorded.
        guard name.count >= 15 else { return nil }
        let prefix = String(name.prefix(15))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        guard name.count == 15 || name.dropFirst(15).first == " " else { return nil }
        return formatter.date(from: prefix)
    }

    /// Newest first; the name settles a tie, so the order does not change from one read to the next.
    private static func sorted(_ items: [ScreenRecordingItem]) -> [ScreenRecordingItem] {
        items.sorted { lhs, rhs in
            if lhs.startedAt != rhs.startedAt { return lhs.startedAt > rhs.startedAt }
            return lhs.name > rhs.name
        }
    }
}
