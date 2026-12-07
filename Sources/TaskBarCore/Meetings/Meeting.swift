import Foundation

/// Where a meeting is in its life. Stored as text, and an unknown value reads as `.ended`.
public enum MeetingState: String, Codable, Sendable, CaseIterable {
    case recording
    case ended
    case summarizing
    case summarized
    /// The app quit or crashed while recording. The journal is complete up to that moment.
    case interrupted
}

/// The calendar event a meeting was started from.
public struct MeetingCalendarEvent: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date

    public init(id: String, title: String, start: Date, end: Date) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let now = Date()
        id = container.value(.id) ?? ""
        title = container.value(.title) ?? ""
        start = container.value(.start) ?? now
        end = container.value(.end) ?? start
    }

    private enum CodingKeys: String, CodingKey { case id, title, start, end }
}

/// The preset a meeting was started with. Only its name and id are kept: the text of the preset
/// the meeting actually used lives in the meeting's own `context/preset.md`.
public struct MeetingPresetReference: Codable, Sendable, Equatable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = container.value(.id) ?? UUID()
        name = container.value(.name) ?? ""
    }

    private enum CodingKeys: String, CodingKey { case id, name }
}

/// The earlier meeting a new one continues, as the new meeting's document records it. Enough to
/// name it and find its folder again; what it said is copied into the new meeting's `context/`.
public struct MeetingReference: Codable, Sendable, Equatable {
    public var id: UUID
    public var title: String
    public var startedAt: Date
    /// The earlier meeting's folder name inside the meetings folder. Folders are never renamed, so
    /// this stays good; the id is what identifies the meeting if the folder has been moved.
    public var folderName: String

    public init(id: UUID, title: String, startedAt: Date, folderName: String) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.folderName = folderName
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = container.value(.title) ?? ""
        startedAt = container.value(.startedAt) ?? Date(timeIntervalSince1970: 0)
        folderName = container.value(.folderName) ?? ""
    }

    private enum CodingKeys: String, CodingKey { case id, title, startedAt, folderName }
}

/// A file the user attached to the meeting beforehand.
public struct MeetingContextFile: Codable, Sendable, Equatable {
    public var name: String
    /// Relative to the meeting folder, e.g. `context/pricing.md`.
    public var relativePath: String
    public var bytes: Int

    public init(name: String, relativePath: String, bytes: Int) {
        self.name = name
        self.relativePath = relativePath
        self.bytes = bytes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = container.value(.name) ?? ""
        relativePath = container.value(.relativePath) ?? ""
        bytes = container.value(.bytes) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case name, relativePath, bytes }
}

/// The Claude session that answers questions about this meeting.
public struct MeetingAgentInfo: Codable, Sendable, Equatable {
    public var sessionID: String?
    /// Sessions that were replaced (the CLI lost one, or the context grew too large). Kept so
    /// deleting the meeting can remove their files too.
    public var previousSessionIDs: [String]
    /// The model that answers during the meeting, as `MeetingModelChoice.storedValue` writes it.
    /// Changing it during the meeting changes the model for the answers that follow. A document
    /// from before the choice existed holds the model the CLI reported here, which reads as a model
    /// name just the same, and which also wrote that meeting's summary (see `summaryModel`).
    public var model: String?
    /// The model for the summary and for questions asked after the meeting. Nil in a document from
    /// before the two were chosen apart.
    public var summaryModel: String?
    /// The exact model the CLI said it ran, from its last turn.
    public var reportedModel: String?
    public var cliVersion: String?
    /// Whether the opening message (instructions, context files) has been sent to this session.
    public var contextSent: Bool
    public var cursor: TranscriptCursor
    /// What the Claude conversation still calls the other side, kept only while the meeting's own
    /// name for them has moved on (`Meeting.renameOtherSide(to:)`). The transcript the session was
    /// sent carries the old name and a resumed conversation cannot be edited, so the next request
    /// tells it the new one, and a turn that took that in clears this.
    public var otherSideNameInSession: String?

    public init(
        sessionID: String? = nil,
        previousSessionIDs: [String] = [],
        model: String? = nil,
        summaryModel: String? = nil,
        reportedModel: String? = nil,
        cliVersion: String? = nil,
        contextSent: Bool = false,
        cursor: TranscriptCursor = TranscriptCursor(),
        otherSideNameInSession: String? = nil
    ) {
        self.sessionID = sessionID
        self.previousSessionIDs = previousSessionIDs
        self.model = model
        self.summaryModel = summaryModel
        self.reportedModel = reportedModel
        self.cliVersion = cliVersion
        self.contextSent = contextSent
        self.cursor = cursor
        self.otherSideNameInSession = otherSideNameInSession
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = container.value(.sessionID)
        previousSessionIDs = container.value(.previousSessionIDs) ?? []
        model = container.value(.model)
        summaryModel = container.value(.summaryModel)
        reportedModel = container.value(.reportedModel)
        cliVersion = container.value(.cliVersion)
        contextSent = container.value(.contextSent) ?? false
        cursor = container.value(.cursor) ?? TranscriptCursor()
        otherSideNameInSession = container.value(.otherSideNameInSession)
    }

    private enum CodingKeys: String, CodingKey {
        case sessionID, previousSessionIDs, model, summaryModel, reportedModel, cliVersion, contextSent, cursor
        case otherSideNameInSession
    }

    /// Every session this meeting ever used, current one first.
    public var allSessionIDs: [String] {
        (sessionID.map { [$0] } ?? []) + previousSessionIDs
    }
}

/// Counters for the finished (or so far recorded) transcript, so a list does not need to read it.
public struct MeetingTranscriptStats: Codable, Sendable, Equatable {
    public var segments: Int
    public var words: Int
    public var durationSeconds: TimeInterval
    /// How many of those segments a second recogniser rewrote (`SegmentRefinement`), and which one.
    /// Zero and nil for a transcript that is the live recogniser's alone, which is also what a
    /// document from before this was kept says.
    public var refinedSegments: Int
    public var refinedBy: String?

    public init(
        segments: Int = 0,
        words: Int = 0,
        durationSeconds: TimeInterval = 0,
        refinedSegments: Int = 0,
        refinedBy: String? = nil
    ) {
        self.segments = segments
        self.words = words
        self.durationSeconds = durationSeconds
        self.refinedSegments = refinedSegments
        self.refinedBy = refinedBy
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        segments = container.value(.segments) ?? 0
        words = container.value(.words) ?? 0
        durationSeconds = container.value(.durationSeconds) ?? 0
        refinedSegments = container.value(.refinedSegments) ?? 0
        refinedBy = container.value(.refinedBy)
    }

    private enum CodingKeys: String, CodingKey { case segments, words, durationSeconds, refinedSegments, refinedBy }
}

/// A screenshot the user sent to the agent during the meeting.
public struct MeetingScreenshot: Codable, Sendable, Equatable {
    public var index: Int
    /// Relative to the meeting folder, e.g. `screenshots/003-00h41m07.jpg`.
    public var file: String
    public var offsetSeconds: TimeInterval

    public init(index: Int, file: String, offsetSeconds: TimeInterval) {
        self.index = index
        self.file = file
        self.offsetSeconds = offsetSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        index = container.value(.index) ?? 0
        file = container.value(.file) ?? ""
        offsetSeconds = container.value(.offsetSeconds) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case index, file, offsetSeconds }
}

/// What happened to one sound of a screen recording, as a meeting's document keeps it. A value this
/// version does not know reads as `notRequested`.
public enum MeetingRecordedSound: String, Codable, Sendable, Equatable {
    case notRequested
    case recorded
    /// Asked for, but macOS did not let TaskBar use it.
    case notAllowed
    /// Asked for and allowed, but no sound ever arrived.
    case nothingArrived
    /// Sound arrived, but most of it came too late to be written.
    case mostlyLost

    public init(_ audio: RecordedAudio) {
        switch audio {
        case .notRequested: self = .notRequested
        case .recorded: self = .recorded
        case .notAllowed: self = .notAllowed
        case .nothingArrived: self = .nothingArrived
        case .mostlyLost: self = .mostlyLost
        }
    }
}

/// A screen recording made while the meeting was being recorded. It belongs to the meeting: the
/// file is in the meeting's `recordings/` folder, and goes to the Trash with it.
public struct MeetingScreenRecording: Codable, Sendable, Equatable {
    /// Relative to the meeting folder, e.g. `recordings/2026-11-28 1430 Safari.mp4`.
    public var file: String
    /// What was recorded: the display's name, the window's application, or "Region".
    public var subject: String
    public var startedAt: Date
    public var durationSeconds: TimeInterval
    public var bytes: Int64
    public var microphone: MeetingRecordedSound
    public var systemAudio: MeetingRecordedSound
    /// Why it ended, when it ended by itself (the window was closed, the disk filled up). Nil for
    /// a recording the person stopped.
    public var endNote: String?
    /// Where the video's first frame falls on the transcript's clock, in seconds: the time of a
    /// transcript line, minus this, is the moment in the video. Nil for a recording made before
    /// this was kept. It is not `startedAt` minus the meeting's start, because the meeting's clock
    /// stops while the Mac sleeps and the wall clock does not.
    public var offsetSeconds: TimeInterval?
    /// The stretches the person paused, cut out of the video: seconds since its first picture, with
    /// nothing taken out. With them the time of a transcript line minus `offsetSeconds` is no longer
    /// the moment in the video; `timeline` does that sum. Empty for a recording that was never paused
    /// and for one made before this was kept.
    public var pauses: [RecordedPause]

    public init(
        file: String,
        subject: String,
        startedAt: Date,
        durationSeconds: TimeInterval,
        bytes: Int64,
        microphone: MeetingRecordedSound = .notRequested,
        systemAudio: MeetingRecordedSound = .notRequested,
        endNote: String? = nil,
        offsetSeconds: TimeInterval? = nil,
        pauses: [RecordedPause] = []
    ) {
        self.file = file
        self.subject = subject
        self.startedAt = startedAt
        self.durationSeconds = durationSeconds
        self.bytes = bytes
        self.microphone = microphone
        self.systemAudio = systemAudio
        self.endNote = endNote
        self.offsetSeconds = offsetSeconds
        self.pauses = pauses
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        file = container.value(.file) ?? ""
        subject = container.value(.subject) ?? ""
        startedAt = container.value(.startedAt) ?? Date(timeIntervalSince1970: 0)
        durationSeconds = container.value(.durationSeconds) ?? 0
        bytes = container.value(.bytes) ?? 0
        let rawMicrophone: String? = container.value(.microphone)
        microphone = rawMicrophone.flatMap(MeetingRecordedSound.init(rawValue:)) ?? .notRequested
        let rawSystemAudio: String? = container.value(.systemAudio)
        systemAudio = rawSystemAudio.flatMap(MeetingRecordedSound.init(rawValue:)) ?? .notRequested
        endNote = container.value(.endNote)
        let offset: TimeInterval? = container.value(.offsetSeconds)
        offsetSeconds = offset.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        pauses = (try? container.decodeIfPresent([RecordedPause].self, forKey: .pauses)) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case file, subject, startedAt, durationSeconds, bytes, microphone, systemAudio, endNote, offsetSeconds, pauses
    }

    /// Where the video sits on the transcript, or nil when that is not known (no offset, or no length).
    public var timeline: RecordingVideoTimeline? {
        RecordingVideoTimeline(offsetSeconds: offsetSeconds, duration: durationSeconds, pauses: pauses)
    }

    /// The line `transcript.md` carries at the moment the video begins, so a reader of the transcript
    /// finds the recording where it belongs: `Screen recording: recordings/<name>.mp4, 13:28`. The
    /// length is left out when it is not known.
    public var transcriptNote: String {
        let length = durationSeconds > 0 ? ", \(TranscriptMarkdown.timecode(durationSeconds))" : ""
        return "Screen recording: \(file)\(length)"
    }

    /// The same moment as a marker in the meeting's journal, or nil when its place is not known.
    public var transcriptMarker: MeetingMarker? {
        offsetSeconds.map { MeetingMarker(at: $0, kind: .note, text: transcriptNote) }
    }

    /// What the journal says about this recording: where it begins and, for each pause, where the
    /// video stops and goes on. The length in the first line is the video's own, with the pauses cut
    /// out, so a reader who adds up the transcript needs the others to know where the video ends.
    /// Empty when the place of the video is not known.
    public var transcriptMarkers: [MeetingMarker] {
        guard let offsetSeconds, let begin = transcriptMarker else { return [] }
        let cuts = (timeline?.pauses ?? []).flatMap { pause in
            [
                MeetingMarker(at: offsetSeconds + pause.start, kind: .note, text: Self.pausedNote),
                MeetingMarker(at: offsetSeconds + pause.end, kind: .note, text: Self.resumedNote)
            ]
        }
        return [begin] + cuts
    }

    public static let pausedNote = "Screen recording paused: the video has nothing from here"
    public static let resumedNote = "Screen recording resumed"
}

/// What is known about the summary written when the meeting ended.
public struct MeetingSummaryInfo: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var model: String?
    /// The start of the summary, for list rows.
    public var preview: String
    public var actionItemCount: Int
    /// The task the action items were exported to, once the user did that.
    public var taskID: UUID?
    /// The note the summary was exported to.
    public var noteID: UUID?

    public init(
        generatedAt: Date,
        model: String? = nil,
        preview: String = "",
        actionItemCount: Int = 0,
        taskID: UUID? = nil,
        noteID: UUID? = nil
    ) {
        self.generatedAt = generatedAt
        self.model = model
        self.preview = preview
        self.actionItemCount = actionItemCount
        self.taskID = taskID
        self.noteID = noteID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = container.value(.generatedAt) ?? Date()
        model = container.value(.model)
        preview = container.value(.preview) ?? ""
        actionItemCount = container.value(.actionItemCount) ?? 0
        taskID = container.value(.taskID)
        noteID = container.value(.noteID)
    }

    private enum CodingKeys: String, CodingKey {
        case generatedAt, model, preview, actionItemCount, taskID, noteID
    }
}

/// Tokens and money spent on this meeting's Claude session.
public struct MeetingUsage: Codable, Sendable, Equatable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    public var costUSD: Double

    public init(
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0,
        costUSD: Double = 0
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.costUSD = costUSD
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        inputTokens = container.value(.inputTokens) ?? 0
        outputTokens = container.value(.outputTokens) ?? 0
        cacheReadTokens = container.value(.cacheReadTokens) ?? 0
        cacheWriteTokens = container.value(.cacheWriteTokens) ?? 0
        costUSD = container.value(.costUSD) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens, costUSD
    }
}

/// The `meeting.json` document: everything about a meeting except its words, which live in the
/// journal and in `transcript.md`.
///
/// Decoding is lenient, like the app's other documents: every field except `id` falls back to a
/// default, so a hand-edited file or one from a newer version still opens. A file without an `id`
/// is rejected, and the store then rebuilds the document from the journal.
public struct Meeting: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var startedAt: Date
    public var endedAt: Date?
    public var state: MeetingState
    /// The language people speak, which the recogniser listens for.
    public var spokenLanguage: MeetingLanguage
    /// The language the assistant answers in.
    public var answerLanguage: MeetingLanguage
    /// What to call the other side, when the user knows (a person's name or a company).
    public var otherPartyName: String?
    public var calendarEvent: MeetingCalendarEvent?
    public var preset: MeetingPresetReference?
    /// The earlier meeting this one carries on from. The earlier document says nothing about it:
    /// "continued in" is found by looking for this reference in the others.
    public var continuesFrom: MeetingReference?
    public var contextFiles: [MeetingContextFile]
    public var agent: MeetingAgentInfo
    public var transcript: MeetingTranscriptStats
    public var screenshots: [MeetingScreenshot]
    /// The screen recordings made while this meeting was recorded, oldest first.
    public var screenRecordings: [MeetingScreenRecording]
    public var summary: MeetingSummaryInfo?
    public var usage: MeetingUsage

    public init(
        id: UUID = UUID(),
        title: String = "",
        createdAt: Date = Date(),
        startedAt: Date? = nil,
        endedAt: Date? = nil,
        state: MeetingState = .recording,
        spokenLanguage: MeetingLanguage = .englishUS,
        answerLanguage: MeetingLanguage? = nil,
        otherPartyName: String? = nil,
        calendarEvent: MeetingCalendarEvent? = nil,
        preset: MeetingPresetReference? = nil,
        continuesFrom: MeetingReference? = nil,
        contextFiles: [MeetingContextFile] = [],
        agent: MeetingAgentInfo = MeetingAgentInfo(),
        transcript: MeetingTranscriptStats = MeetingTranscriptStats(),
        screenshots: [MeetingScreenshot] = [],
        screenRecordings: [MeetingScreenRecording] = [],
        summary: MeetingSummaryInfo? = nil,
        usage: MeetingUsage = MeetingUsage()
    ) {
        self.schemaVersion = Meeting.currentSchemaVersion
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.startedAt = startedAt ?? createdAt
        self.endedAt = endedAt
        self.state = state
        self.spokenLanguage = spokenLanguage
        self.answerLanguage = answerLanguage ?? spokenLanguage
        self.otherPartyName = otherPartyName
        self.calendarEvent = calendarEvent
        self.preset = preset
        self.continuesFrom = continuesFrom
        self.contextFiles = contextFiles
        self.agent = agent
        self.transcript = transcript
        self.screenshots = screenshots
        self.screenRecordings = screenRecordings
        self.summary = summary
        self.usage = usage
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, title, createdAt, startedAt, endedAt, state, spokenLanguage, answerLanguage
        case otherPartyName, calendarEvent, preset, continuesFrom, contextFiles, agent, transcript, screenshots
        case screenRecordings, summary, usage
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = container.value(.schemaVersion) ?? Meeting.currentSchemaVersion
        // The one required field: without it the document cannot be matched to its journal.
        id = try container.decode(UUID.self, forKey: .id)
        title = container.value(.title) ?? ""
        createdAt = container.value(.createdAt) ?? Date()
        startedAt = container.value(.startedAt) ?? createdAt
        endedAt = container.value(.endedAt)
        let rawState: String? = container.value(.state)
        state = rawState.flatMap(MeetingState.init(rawValue:)) ?? .ended
        let rawSpoken: String? = container.value(.spokenLanguage)
        spokenLanguage = rawSpoken.flatMap(MeetingLanguage.init(rawValue:)) ?? .englishUS
        let rawAnswer: String? = container.value(.answerLanguage)
        answerLanguage = rawAnswer.flatMap(MeetingLanguage.init(rawValue:)) ?? spokenLanguage
        otherPartyName = container.value(.otherPartyName)
        calendarEvent = container.value(.calendarEvent)
        preset = container.value(.preset)
        continuesFrom = container.value(.continuesFrom)
        contextFiles = container.value(.contextFiles) ?? []
        agent = container.value(.agent) ?? MeetingAgentInfo()
        transcript = container.value(.transcript) ?? MeetingTranscriptStats()
        screenshots = container.value(.screenshots) ?? []
        screenRecordings = container.value(.screenRecordings) ?? []
        summary = container.value(.summary)
        usage = container.value(.usage) ?? MeetingUsage()
    }

    /// Title to show in lists: the title, or a placeholder for a meeting started without one.
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled meeting" : trimmed
    }
}

private extension KeyedDecodingContainer {
    /// A value that may be missing or of the wrong type; either way the caller's default applies.
    func value<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}
