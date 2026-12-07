import Foundation

// The journal is the source of truth for a meeting: an append-only JSON Lines file, one event per
// line. Everything else (transcript.md, the echo-filtered view, the agent's cursor) can be rebuilt
// from it, and a crash can only damage the line being written.

/// The first line of a journal.
public struct MeetingJournalHeader: Sendable, Equatable {
    public static let currentVersion = 1

    public var version: Int
    public var id: UUID
    public var startedAt: Date
    /// The language each source was recognised in when the meeting started.
    public var languages: [MeetingSpeaker: MeetingLanguage]

    public init(
        version: Int = MeetingJournalHeader.currentVersion,
        id: UUID,
        startedAt: Date,
        languages: [MeetingSpeaker: MeetingLanguage]
    ) {
        self.version = version
        self.id = id
        self.startedAt = startedAt
        self.languages = languages
    }

    public func language(for speaker: MeetingSpeaker) -> MeetingLanguage? {
        languages[speaker]
    }
}

/// Something that happened in the meeting that is not speech.
public struct MeetingMarker: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        /// A source switched to another recognition language (`speaker`, `language`).
        case language
        /// A source restarted, for instance after the audio device changed (`speaker`).
        case restart
        case paused
        case resumed
        case microphoneMuted
        case microphoneUnmuted
        /// Audio was lost (`speaker`, `seconds`).
        case dropped
        /// Free text (`text`).
        case note
        /// A kind written by a newer version of the app. Kept so the line still decodes.
        case unknown
    }

    public var at: TimeInterval
    public var kind: Kind
    public var speaker: MeetingSpeaker?
    public var language: MeetingLanguage?
    public var seconds: TimeInterval?
    public var text: String?

    public init(
        at: TimeInterval,
        kind: Kind,
        speaker: MeetingSpeaker? = nil,
        language: MeetingLanguage? = nil,
        seconds: TimeInterval? = nil,
        text: String? = nil
    ) {
        self.at = at
        self.kind = kind
        self.speaker = speaker
        self.language = language
        self.seconds = seconds
        self.text = text
    }
}

/// A second recogniser's text for a segment that was already written to the journal. The segment's
/// line is never rewritten: the journal is append-only, so the revision is a line of its own, and
/// reading the journal puts the two together (`TranscriptSegment.refinement` keeps both texts).
public struct SegmentRevision: Sendable, Equatable {
    public var speaker: MeetingSpeaker
    public var sequence: Int
    public var text: String
    public var engine: String
    /// Meeting time at which the text arrived, which with the segment's end is how long it took.
    public var at: TimeInterval

    public init(speaker: MeetingSpeaker, sequence: Int, text: String, engine: String, at: TimeInterval) {
        self.speaker = speaker
        self.sequence = sequence
        self.text = text
        self.engine = engine
        self.at = at
    }

    /// The id of the segment this revises, as `TranscriptSegment.id` writes it.
    public var segmentID: String { "\(speaker.rawValue)-\(sequence)" }
}

/// One line of the journal.
public enum MeetingJournalEvent: Sendable, Equatable {
    case started(MeetingJournalHeader)
    case segment(TranscriptSegment)
    case marker(MeetingMarker)
    case revision(SegmentRevision)
    case ended(at: TimeInterval, reason: String)
}

/// A journal read back from disk.
public struct MeetingJournal: Sendable, Equatable {
    public struct End: Sendable, Equatable {
        public var at: TimeInterval
        public var reason: String

        public init(at: TimeInterval, reason: String) {
            self.at = at
            self.reason = reason
        }
    }

    public var header: MeetingJournalHeader?
    /// In the order they were written, which is the order they were finalized. A segment that a
    /// revision line rewrote carries the revised text, and the live text in `refinement`.
    public var segments: [TranscriptSegment]
    public var markers: [MeetingMarker]
    public var end: End?
    /// Lines in the middle of the file that could not be read. A torn last line is not counted:
    /// that is what an interrupted write looks like.
    public var discardedLines: Int

    public init(
        header: MeetingJournalHeader? = nil,
        segments: [TranscriptSegment] = [],
        markers: [MeetingMarker] = [],
        end: End? = nil,
        discardedLines: Int = 0
    ) {
        self.header = header
        self.segments = segments
        self.markers = markers
        self.end = end
        self.discardedLines = discardedLines
    }

    /// A journal without an end line belongs to a meeting that never finished cleanly.
    public var isInterrupted: Bool { end == nil }

    /// Length of the meeting: the recorded end, or the last thing that happened when there is none.
    public var duration: TimeInterval {
        if let end { return end.at }
        let lastSegment = segments.map(\.end).max() ?? 0
        let lastMarker = markers.map(\.at).max() ?? 0
        return max(lastSegment, lastMarker, 0)
    }
}

// MARK: Line format

/// All the fields any line can carry. A line is decoded into this and then validated per `type`,
/// which keeps the format forgiving: an unknown `type` or an extra key never fails a read.
private struct JournalLine: Codable {
    var type: String
    var v: Int?
    var id: UUID?
    var startedAt: Date?
    var languages: [String: String]?
    var speaker: String?
    var n: Int?
    var start: TimeInterval?
    var end: TimeInterval?
    var language: String?
    var text: String?
    var words: [TimedWord]?
    var at: TimeInterval?
    var kind: String?
    var seconds: TimeInterval?
    var reason: String?
    var engine: String?

    init(type: String) {
        self.type = type
    }
}

private enum JournalCoding {
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        // Compact on purpose: one event, one line. JSON escapes newlines inside strings, so a
        // transcript containing line breaks cannot split a record.
        encoder.outputFormatting = [.withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func line(for event: MeetingJournalEvent) -> JournalLine {
        switch event {
        case .started(let header):
            var line = JournalLine(type: "start")
            line.v = header.version
            line.id = header.id
            line.startedAt = header.startedAt
            line.languages = Dictionary(
                uniqueKeysWithValues: header.languages.map { ($0.key.rawValue, $0.value.rawValue) }
            )
            return line
        case .segment(let segment):
            var line = JournalLine(type: "segment")
            line.speaker = segment.speaker.rawValue
            line.n = segment.sequence
            line.start = milliseconds(segment.start)
            line.end = milliseconds(segment.end)
            line.language = segment.language.rawValue
            line.text = segment.text
            line.words = segment.words.map {
                TimedWord(start: milliseconds($0.start), end: milliseconds($0.end), text: $0.text)
            }
            return line
        case .marker(let marker):
            var line = JournalLine(type: "marker")
            line.at = milliseconds(marker.at)
            line.kind = marker.kind.rawValue
            line.speaker = marker.speaker?.rawValue
            line.language = marker.language?.rawValue
            line.seconds = marker.seconds.map(milliseconds)
            line.text = marker.text
            return line
        case .revision(let revision):
            var line = JournalLine(type: "revision")
            line.speaker = revision.speaker.rawValue
            line.n = revision.sequence
            line.text = revision.text
            line.engine = revision.engine
            line.at = milliseconds(revision.at)
            return line
        case .ended(let at, let reason):
            var line = JournalLine(type: "end")
            line.at = milliseconds(at)
            line.reason = reason
            return line
        }
    }

    /// Times are stored to the millisecond. Recogniser times carry float noise such as
    /// 3.5549999999999997, which would bloat every word of every line for no benefit.
    private static func milliseconds(_ seconds: TimeInterval) -> TimeInterval {
        (seconds * 1000).rounded() / 1000
    }

    enum Decoded {
        case event(MeetingJournalEvent)
        /// A well-formed line of a type this version does not know.
        case unknownType
        case invalid
    }

    static func event(from line: JournalLine, header: MeetingJournalHeader?) -> Decoded {
        switch line.type {
        case "start":
            guard let id = line.id, let startedAt = line.startedAt else { return .invalid }
            var languages: [MeetingSpeaker: MeetingLanguage] = [:]
            for (key, value) in line.languages ?? [:] {
                if let speaker = MeetingSpeaker(rawValue: key), let language = MeetingLanguage(rawValue: value) {
                    languages[speaker] = language
                }
            }
            return .event(.started(MeetingJournalHeader(
                version: line.v ?? MeetingJournalHeader.currentVersion,
                id: id,
                startedAt: startedAt,
                languages: languages
            )))

        case "segment":
            guard
                let speaker = line.speaker.flatMap(MeetingSpeaker.init(rawValue:)),
                let sequence = line.n, let start = line.start, let end = line.end, let text = line.text
            else { return .invalid }
            // A hand-edited or newer language code falls back to what the meeting started with.
            let language = line.language.flatMap(MeetingLanguage.init(rawValue:))
                ?? header?.language(for: speaker)
                ?? .englishUS
            return .event(.segment(TranscriptSegment(
                speaker: speaker,
                sequence: sequence,
                start: start,
                end: end,
                text: text,
                language: language,
                words: line.words ?? []
            )))

        case "marker":
            guard let at = line.at, let kind = line.kind else { return .invalid }
            return .event(.marker(MeetingMarker(
                at: at,
                kind: MeetingMarker.Kind(rawValue: kind) ?? .unknown,
                speaker: line.speaker.flatMap(MeetingSpeaker.init(rawValue:)),
                language: line.language.flatMap(MeetingLanguage.init(rawValue:)),
                seconds: line.seconds,
                text: line.text
            )))

        case "revision":
            guard
                let speaker = line.speaker.flatMap(MeetingSpeaker.init(rawValue:)),
                let sequence = line.n, let text = line.text, let engine = line.engine
            else { return .invalid }
            return .event(.revision(SegmentRevision(
                speaker: speaker, sequence: sequence, text: text, engine: engine, at: line.at ?? 0
            )))

        case "end":
            guard let at = line.at else { return .invalid }
            return .event(.ended(at: at, reason: line.reason ?? "unknown"))

        default:
            return .unknownType
        }
    }
}

// MARK: Reader

public enum MeetingJournalReader {
    /// Reads a whole journal. A missing file throws; a damaged one never does.
    public static func read(at url: URL) throws -> MeetingJournal {
        parse(try Data(contentsOf: url))
    }

    /// Parses journal bytes. Split out from `read` so a torn file can be tested without a disk.
    public static func parse(_ data: Data) -> MeetingJournal {
        let decoder = JournalCoding.makeDecoder()
        let lines = data
            .split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
            .filter { chunk in chunk.contains { !Self.isWhitespace($0) } }

        var journal = MeetingJournal()
        // Where each segment is, so a revision finds it without a search through the whole meeting.
        var positions: [String: Int] = [:]
        for (index, chunk) in lines.enumerated() {
            let decoded: JournalCoding.Decoded
            if let line = try? decoder.decode(JournalLine.self, from: Data(chunk)) {
                decoded = JournalCoding.event(from: line, header: journal.header)
            } else {
                decoded = .invalid
            }

            switch decoded {
            case .unknownType:
                continue
            case .invalid:
                // Only the last line can be torn by a crash. Anywhere else it is real damage.
                if index < lines.count - 1 { journal.discardedLines += 1 }
            case .event(let event):
                switch event {
                case .started(let header):
                    if journal.header == nil { journal.header = header }
                case .segment(let segment):
                    positions[segment.id] = journal.segments.count
                    journal.segments.append(segment)
                case .marker(let marker):
                    journal.markers.append(marker)
                case .revision(let revision):
                    // A revision of a segment that is not there (its line was damaged) has nothing
                    // to revise. The line stays in the file for whoever reads it by hand.
                    if let position = positions[revision.segmentID] {
                        journal.segments[position] = journal.segments[position]
                            .replacingText(with: revision.text, by: revision.engine)
                    }
                case .ended(let at, let reason):
                    journal.end = MeetingJournal.End(at: at, reason: reason)
                }
            }
        }
        return journal
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0D
    }
}

// MARK: Writer

public enum MeetingJournalError: Error, Equatable {
    case cannotOpen(errno: Int32)
    case writeFailed(errno: Int32)
    case closed
}

/// Appends events to a journal, one `write` per event.
///
/// Deliberately not `Sendable`: one owner (the recording actor) appends, which keeps the lines
/// in order without a lock. The file is opened with `O_APPEND`, so each line lands at the end
/// even when the same file is reopened after a restart.
public final class MeetingJournalWriter {
    private var descriptor: Int32
    private let encoder = JournalCoding.makeEncoder()

    /// Opens the journal, creating it (mode 0600) and its folders when they do not exist yet.
    /// An existing journal is appended to.
    public init(url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let descriptor = open(url.path, O_RDWR | O_APPEND | O_CREAT, 0o600)
        guard descriptor >= 0 else { throw MeetingJournalError.cannotOpen(errno: errno) }
        self.descriptor = descriptor

        // A crash mid-write leaves a last line without its newline. Appending straight after it
        // would glue the next event onto the torn one and lose both.
        let size = lseek(descriptor, 0, SEEK_END)
        if size > 0 {
            var last: UInt8 = 0
            if pread(descriptor, &last, 1, size - 1) == 1, last != UInt8(ascii: "\n") {
                try writeAll(Data([UInt8(ascii: "\n")]))
            }
        }
    }

    deinit {
        if descriptor >= 0 { Darwin.close(descriptor) }
    }

    public func append(_ event: MeetingJournalEvent) throws {
        guard descriptor >= 0 else { throw MeetingJournalError.closed }
        var data = try encoder.encode(JournalCoding.line(for: event))
        data.append(UInt8(ascii: "\n"))
        try writeAll(data)
    }

    /// Flushes to the disk. Cheap enough to call every few seconds, too slow for every event, so
    /// the caller decides when.
    public func synchronize() {
        guard descriptor >= 0 else { return }
        fsync(descriptor)
    }

    public func close() {
        guard descriptor >= 0 else { return }
        Darwin.close(descriptor)
        descriptor = -1
    }

    private func writeAll(_ data: Data) throws {
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let written = write(descriptor, base + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw MeetingJournalError.writeFailed(errno: errno)
                }
                offset += written
            }
        }
    }
}
