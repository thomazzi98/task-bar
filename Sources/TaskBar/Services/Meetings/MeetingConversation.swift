import Foundation
import TaskBarCore

/// What a meeting needs from the outside world, apart from its audio.
struct MeetingSessionEnvironment: Sendable {
    var store: MeetingStore
    /// Claude Code's `projects` folder, where a session's conversation is saved.
    var claudeProjectsDirectory: URL
    /// Claude Code's `sessions` folder, where each running process announces itself.
    var claudeSessionsDirectory: URL
    /// Nil when Claude Code is not installed: the meeting is then transcript-only.
    var claudeExecutable: URL?
    /// The model a meeting answers with when nothing else says.
    var liveModel: MeetingModelChoice
    /// The model that writes the summary and answers questions after the meeting, for a meeting
    /// whose document does not name one.
    var summaryModel: MeetingModelChoice
    var timeZone: TimeZone = .current
    /// A second recogniser that rewrites finished segments, for a meeting that has the setting on.
    /// Nil leaves the transcript to the live recogniser.
    var speechRefiner: (any SpeechRefining)?
}

enum MeetingSessionError: LocalizedError, Equatable {
    /// The on-device speech engine this needs ships with macOS 26.
    case unavailable
    case claudeMissing
    /// The meeting's Claude session is open in a terminal. Two processes writing one conversation
    /// would corrupt it, so TaskBar waits until the user closes it there.
    case sessionInUse
    case noTranscript

    var errorDescription: String? {
        switch self {
        case .unavailable: "Meetings need macOS 26 or later."
        case .claudeMissing: "Claude Code is not installed on this Mac."
        case .sessionInUse: "This meeting is open in Claude Code. Close it there first, then try again."
        case .noTranscript: "This meeting has no transcript to work from."
        }
    }
}

/// One turn with a meeting's saved Claude session, outside the live meeting: the summary written
/// when it ends, a later "Summarize now", or a question asked from the history.
///
/// It runs on the meeting's summary model, not the live one: nobody is waiting on it mid-conversation.
/// The session is the same, so the process resumes it with another `--model`.
///
/// It resumes the stored conversation when its file exists. When it does not (Claude Code was
/// missing during the meeting, or the file was cleaned up) it starts a new session that is first
/// given the meeting's context and then the whole transcript, so the answer does not depend on how
/// the meeting went.
@MainActor
struct MeetingConversation {
    struct Outcome: Sendable {
        var text: String
        var usage: ClaudeTurnUsage
        var firstTokenLatency: TimeInterval?
        var duration: TimeInterval
        /// What the CLI reported about itself, to record in `meeting.json`.
        var model: String?
        var cliVersion: String?
        /// The cursor after the transcript text this turn carried, once Claude took it in.
        var cursor: TranscriptCursor?
    }

    let folder: MeetingFolder
    let meeting: Meeting
    let environment: MeetingSessionEnvironment
    /// The transcript as the echo filter finally saw it.
    let segments: [FilteredSegment]
    let context: MeetingContext

    private var names: SpeakerNames {
        SpeakerNames(me: "Me", them: meeting.otherSideLabel)
    }

    /// The summary, with the text streaming through `onText` as it is written.
    func summarize(onText: @escaping @MainActor (String) -> Void) async throws -> Outcome {
        let headings = MeetingSummaryHeadings.headings(for: meeting.answerLanguage)
        return try await run(profile: .summary, onText: onText) { agent, prepared in
            await agent.summarize(transcriptUpdate: prepared.text, headings: headings, renameNote: prepared.renameNote)
        }
    }

    func ask(_ action: MeetingAction, onText: @escaping @MainActor (String) -> Void) async throws -> Outcome {
        try await run(profile: .live, onText: onText) { agent, prepared in
            await agent.ask(MeetingAgentRequest(action: action, transcriptUpdate: prepared.text, renameNote: prepared.renameNote))
        }
    }

    // MARK: Private

    private func run(
        profile: ClaudeSessionArguments.Profile,
        onText: @escaping @MainActor (String) -> Void,
        send: (MeetingAgent, Prepared) async -> AsyncThrowingStream<MeetingAgentEvent, Error>
    ) async throws -> Outcome {
        guard let executable = environment.claudeExecutable else { throw MeetingSessionError.claudeMissing }
        guard let sessionID = meeting.agent.sessionID else { throw MeetingSessionError.noTranscript }
        try Self.refuseWhenOpenElsewhere(sessionID: sessionID, directory: environment.claudeSessionsDirectory)
        // Claude Code may have removed the session since the meeting (it does after its retention
        // period); the copy kept in the folder is what lets it be resumed instead of started over.
        if MeetingSessionBackup.restoreIfMissing(
            sessionID: sessionID, folder: folder, projectsDirectory: environment.claudeProjectsDirectory
        ) {
            Log.meeting.info("the meeting's Claude session was put back from the copy in its folder")
        }

        let configuration = MeetingAgent.configuration(
            profile: profile,
            executable: executable,
            meetingFolder: folder.url,
            projectsDirectory: environment.claudeProjectsDirectory,
            sessionID: sessionID,
            title: meeting.title,
            model: meeting.agent.chosenSummaryModel(default: environment.summaryModel),
            allowsWebSearch: false,
            spokenLanguage: meeting.spokenLanguage.englishName,
            answerLanguage: meeting.answerLanguage.englishName
        )
        let session = ClaudeStreamSession(configuration: configuration)
        let agent = MeetingAgent(
            runner: session,
            spokenLanguage: meeting.spokenLanguage.englishName,
            answerLanguage: meeting.answerLanguage.englishName,
            terminate: { session.terminateNow() }
        )

        do {
            let prepared = try await prepare(agent, start: configuration.plannedArguments().start)
            var outcome = try await stream(
                await send(agent, prepared),
                cursor: prepared.cursor,
                onText: onText
            )
            let initialization = await session.lastInitialization
            outcome.model = initialization?.model
            outcome.cliVersion = initialization?.cliVersion
            await agent.shutdown()
            return outcome
        } catch {
            await agent.shutdown()
            throw error
        }
    }

    /// What a turn carries besides its request.
    private struct Prepared {
        /// The transcript text the conversation has not seen.
        var text: String?
        var cursor: TranscriptCursor
        /// For a resumed conversation that was sent the transcript under another name for the
        /// other side. A new one is sent the current names, so it needs none.
        var renameNote: String?
    }

    /// The transcript text this turn carries, after making sure the session knows the meeting.
    private func prepare(_ agent: MeetingAgent, start: ClaudeSessionArguments.Start) async throws -> Prepared {
        switch start {
        case .resume:
            // The conversation already holds everything up to the cursor, context included.
            await agent.markContextSent()
            let update = MeetingTranscriptFormatter.update(
                segments: segments, cursor: meeting.agent.cursor, partials: [:], names: names
            )
            return Prepared(text: update.text, cursor: update.cursor, renameNote: meeting.otherSideRenameNote)
        case .new:
            try await agent.warmUp(context: context)
            let text = MeetingTranscriptFormatter.full(segments: segments, names: names)
            let cursor = MeetingTranscriptFormatter.update(
                segments: segments, cursor: TranscriptCursor(), partials: [:], names: names
            ).cursor
            return Prepared(text: text, cursor: cursor)
        }
    }

    private func stream(
        _ events: AsyncThrowingStream<MeetingAgentEvent, Error>,
        cursor: TranscriptCursor,
        onText: @MainActor (String) -> Void
    ) async throws -> Outcome {
        var acknowledged = false
        var outcome: Outcome?
        var latest = ""
        for try await event in events {
            switch event {
            case .acknowledged:
                acknowledged = true
            case .answer(let text):
                latest = text
                onText(text)
            case .finished(let text, let usage, let latency, let duration):
                outcome = Outcome(
                    text: text.isEmpty ? latest : text,
                    usage: usage,
                    firstTokenLatency: latency,
                    duration: duration,
                    cursor: acknowledged ? cursor : nil
                )
            case .activity, .rateLimitWarning:
                break
            }
        }
        // Dropping the stream is how a turn is stopped: it ends quietly, and is not a failure.
        if Task.isCancelled { throw CancellationError() }
        guard var outcome else { throw ClaudeSessionError.failed("Claude ended without an answer.") }
        outcome.cursor = acknowledged ? cursor : nil
        return outcome
    }

    /// A live Claude Code process on this session's id means the user has it open in a terminal.
    static func refuseWhenOpenElsewhere(sessionID: String, directory: URL) throws {
        let open = SessionRegistry(directory: directory).records().contains { record in
            record.sessionID.lowercased() == sessionID.lowercased() && !OwnedProcesses.contains(record.pid)
        }
        if open { throw MeetingSessionError.sessionInUse }
    }

    // MARK: Context

    /// What Claude is told about a meeting before it starts: who, when, in which language, and the
    /// material attached to it. Small text files are included whole; anything else is named, and the
    /// assistant reads it with its tools if a question needs it.
    static func context(
        for meeting: Meeting,
        folder: MeetingFolder,
        timeZone: TimeZone,
        preset: MeetingPreset?,
        extraInstructions: String,
        extraAnswerStyle: String = ""
    ) -> MeetingContext {
        func joined(_ parts: [String]) -> String {
            parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }
        return MeetingContext(
            title: meeting.title,
            startedAt: meeting.startedAt,
            timeZone: timeZone,
            spokenLanguageCode: meeting.spokenLanguage.rawValue,
            answerLanguageCode: meeting.answerLanguage.rawValue,
            userName: preset?.userName ?? "",
            userRole: preset?.userRole ?? "",
            otherPartyName: meeting.otherPartyName ?? "",
            instructions: joined([preset?.instructions ?? "", extraInstructions]),
            answerStyle: joined([preset?.answerStyle ?? "", extraAnswerStyle]),
            glossary: preset?.glossary ?? "",
            previousMeeting: MeetingContinuation.previousMeeting(for: meeting, folder: folder),
            files: meeting.contextFiles.map { file in
                MeetingContext.ContextFile.reading(
                    folder.resolve(relativePath: file.relativePath), relativePath: file.relativePath, bytes: file.bytes
                )
            }
        )
    }

    /// For a meeting loaded from disk: the instructions come from the `context/preset.md` the
    /// meeting kept, since the preset itself may have changed or been deleted since.
    static func storedContext(for meeting: Meeting, folder: MeetingFolder, timeZone: TimeZone) -> MeetingContext {
        let stored = (try? String(contentsOf: folder.presetContextFile, encoding: .utf8)) ?? ""
        return context(for: meeting, folder: folder, timeZone: timeZone, preset: nil, extraInstructions: stored)
    }

    /// The transcript of a saved meeting, as the echo filter settles it: the journal is the truth,
    /// the filter is a view of it.
    static func savedSegments(of folder: MeetingFolder) -> [FilteredSegment] {
        guard let journal = try? MeetingJournalReader.read(at: folder.journalFile) else { return [] }
        return EchoFilter().apply(to: journal.segments, themFinalizedThrough: nil)
    }
}
