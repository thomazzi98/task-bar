import Foundation
import TaskBarCore

/// Working with a meeting that is already saved, from the history: summarising an interrupted one,
/// regenerating a summary, asking a question. None of it needs a live session.
extension MeetingSession {
    /// What a finished summary leaves behind: the updated document, and what the report wants to show.
    struct SummaryResult {
        var meeting: Meeting
        var actionItems: [MeetingActionItem]
        var text: String
        var usage: ClaudeTurnUsage
        var firstTokenLatency: TimeInterval?
    }

    /// Writes (or rewrites) the summary of a saved meeting. This is the one way a summary is written:
    /// when a recording stops it runs as a job on the saved meeting, in a process of its own, so the
    /// next recording is not held up and does not disturb it. The text streams through `onText`. A
    /// failure, or a cancelled job, puts the meeting's state back as it was.
    static func summarize(
        folder: MeetingFolder,
        environment: MeetingSessionEnvironment,
        onText: @escaping @MainActor (String) -> Void
    ) async throws -> SummaryResult {
        let (conversation, original) = try conversationForSavedMeeting(folder, environment: environment)

        var meeting = original
        meeting.state = .summarizing
        try environment.store.save(meeting, in: folder)

        do {
            let outcome = try await conversation.summarize(onText: onText)
            // The document as it is now: the meeting may have been renamed while the summary ran.
            meeting = environment.store.load(folder) ?? original
            let items = try apply(outcome, to: &meeting, folder: folder, timeZone: environment.timeZone)
            try environment.store.save(meeting, in: folder)
            await environment.store.refreshIndex()
            // The summary is now part of the conversation, so the copy next to the meeting is stale.
            backUpClaudeSession(of: meeting, folder: folder, environment: environment)
            return SummaryResult(
                meeting: meeting, actionItems: items, text: outcome.text,
                usage: outcome.usage, firstTokenLatency: outcome.firstTokenLatency
            )
        } catch {
            var restored = environment.store.load(folder) ?? original
            restored.state = original.state
            do {
                try environment.store.save(restored, in: folder)
            } catch let saveError {
                Log.meeting.error("putting the meeting's state back failed: \(Log.describe(saveError), privacy: .public)")
            }
            throw error
        }
    }

    /// Asks about a saved meeting in its own Claude session, so the answer comes with everything the
    /// live assistant already knew. `action` is what is asked for (a typed question, the follow-up
    /// email...) and `question` how the exchange is written down in `assistant.md`. The text streams
    /// through `onText`.
    static func ask(
        folder: MeetingFolder,
        action: MeetingAction,
        question: String,
        environment: MeetingSessionEnvironment,
        onText: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let (conversation, original) = try conversationForSavedMeeting(folder, environment: environment)
        let outcome = try await conversation.ask(action, onText: onText)

        // The document as it is now, with only this turn's changes added: a rename, "Add to Tasks"
        // or "Save as note" done while the answer streamed would otherwise be undone by saving the
        // copy loaded before it.
        var meeting = environment.store.load(folder) ?? original
        meeting.applyTurn(
            usage: outcome.usage, cursor: outcome.cursor, reportedModel: outcome.model, cliVersion: outcome.cliVersion,
            contextSent: true, knowsOtherSideName: outcome.cursor != nil
        )
        do {
            try environment.store.save(meeting, in: folder)
        } catch {
            Log.meeting.error("saving meeting.json after a question failed: \(Log.describe(error), privacy: .public)")
        }
        recordInAssistantLog(question: question, answer: outcome.text, in: folder, timeZone: environment.timeZone)
        return outcome.text
    }

    /// Adds the exchange to the meeting's `assistant.md`, next to what was asked while it ran, so
    /// the file that Claude Code and the person read has all of it.
    private static func recordInAssistantLog(question: String, answer: String, in folder: MeetingFolder, timeZone: TimeZone) {
        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let entry = MeetingAssistantLog.entry(afterMeetingQuestion: question, answer: answer, askedAt: Date(), timeZone: timeZone)
        do {
            try MeetingAssistantLog.append(entry, to: folder)
        } catch {
            Log.meeting.error("adding a question to assistant.md failed: \(Log.describe(error), privacy: .public)")
        }
    }

    private static func conversationForSavedMeeting(
        _ folder: MeetingFolder,
        environment: MeetingSessionEnvironment
    ) throws -> (MeetingConversation, Meeting) {
        guard let meeting = environment.store.load(folder) else { throw MeetingSessionError.noTranscript }
        let segments = MeetingConversation.savedSegments(of: folder)
        guard !segments.isEmpty else { throw MeetingSessionError.noTranscript }
        // Checked up front, so a refusal does not first rewrite the meeting's state.
        if let sessionID = meeting.agent.sessionID {
            try MeetingConversation.refuseWhenOpenElsewhere(sessionID: sessionID, directory: environment.claudeSessionsDirectory)
        }
        let conversation = MeetingConversation(
            folder: folder,
            meeting: meeting,
            environment: environment,
            segments: segments,
            context: MeetingConversation.storedContext(for: meeting, folder: folder, timeZone: environment.timeZone)
        )
        return (conversation, meeting)
    }
}
