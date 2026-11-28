import Foundation
import TaskBarCore

/// Working with a meeting that is already saved, from the history: summarising an interrupted one,
/// regenerating a summary, asking a question. None of it needs a live session.
extension MeetingSession {
    /// Writes (or rewrites) the summary of a saved meeting and returns the updated document. The
    /// summary text streams through `onText`. A failure puts the meeting's state back as it was.
    static func summarize(
        folder: MeetingFolder,
        environment: MeetingSessionEnvironment,
        onText: @escaping @MainActor (String) -> Void
    ) async throws -> (meeting: Meeting, actionItems: [MeetingActionItem]) {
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
            try? environment.store.writeIndex()
            return (meeting, items)
        } catch {
            var restored = environment.store.load(folder) ?? original
            restored.state = original.state
            try? environment.store.save(restored, in: folder)
            throw error
        }
    }

    /// Asks a question about a saved meeting in its own Claude session, so the answer comes with
    /// everything the live assistant already knew. The text streams through `onText`.
    static func ask(
        folder: MeetingFolder,
        question: String,
        environment: MeetingSessionEnvironment,
        onText: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let (conversation, original) = try conversationForSavedMeeting(folder, environment: environment)
        let outcome = try await conversation.ask(question, onText: onText)

        var meeting = original
        meeting.usage = meeting.usage.adding(outcome.usage)
        if let cursor = outcome.cursor { meeting.agent.cursor = meeting.agent.cursor.advanced(to: cursor) }
        meeting.agent.contextSent = true
        try? environment.store.save(meeting, in: folder)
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
