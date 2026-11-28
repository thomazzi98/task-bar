import Foundation

extension MeetingUsage {
    /// This usage with one more turn's tokens and cost added.
    public func adding(_ turn: ClaudeTurnUsage) -> MeetingUsage {
        MeetingUsage(
            inputTokens: inputTokens + turn.inputTokens,
            outputTokens: outputTokens + turn.outputTokens,
            cacheReadTokens: cacheReadTokens + turn.cacheReadTokens,
            cacheWriteTokens: cacheWriteTokens + turn.cacheWriteTokens,
            costUSD: costUSD + (turn.costUSD ?? 0)
        )
    }
}

extension Meeting {
    /// What the other side is called in the transcript: the name the person gave, or "Them".
    public var otherSideLabel: String {
        let name = otherPartyName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Them" : name
    }

    /// Writes a turn with the meeting's Claude session into the document, from whichever document
    /// the caller holds: the live session's, or one just loaded from disk after the turn. Only this
    /// turn's changes are applied (what it cost, how far the conversation now reaches, what the CLI
    /// said about itself), so a rename or a task saved while the answer was streaming is not undone
    /// by writing back a copy that was loaded before it.
    ///
    /// - Parameters:
    ///   - usage: What the turn spent, added to the meeting's total.
    ///   - cursor: Where in the transcript the conversation now reaches, when the CLI took the
    ///     message in. Only ever moves forward.
    ///   - contextSent: The session now holds the meeting's opening context.
    ///   - knowsOtherSideName: The turn carried the other side's current name, so the session no
    ///     longer calls them anything else.
    public mutating func applyTurn(
        usage: ClaudeTurnUsage? = nil,
        cursor: TranscriptCursor? = nil,
        reportedModel: String? = nil,
        cliVersion: String? = nil,
        contextSent: Bool = false,
        knowsOtherSideName: Bool = false
    ) {
        if let usage { self.usage = self.usage.adding(usage) }
        if let cursor { agent.cursor = agent.cursor.advanced(to: cursor) }
        agent.reportedModel = reportedModel ?? agent.reportedModel
        agent.cliVersion = cliVersion ?? agent.cliVersion
        if contextSent { agent.contextSent = true }
        if knowsOtherSideName { agent.otherSideNameInSession = nil }
    }

    /// Gives the other side a new name, and remembers what the Claude conversation still calls them
    /// until it has been told. An empty name goes back to "Them"; renaming back to the name the
    /// conversation knows leaves nothing to tell.
    public mutating func renameOtherSide(to name: String) {
        let before = otherSideLabel
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        otherPartyName = trimmed.isEmpty ? nil : trimmed
        let after = otherSideLabel
        if agent.otherSideNameInSession == after {
            agent.otherSideNameInSession = nil
        } else if agent.otherSideNameInSession == nil, before != after {
            agent.otherSideNameInSession = before
        }
    }

    /// What to say to the resumed conversation before its next request, when the other side has
    /// been renamed since it was told; nil when there is nothing to say.
    public var otherSideRenameNote: String? {
        guard let known = agent.otherSideNameInSession, known != otherSideLabel else { return nil }
        return MeetingPrompt.otherSideRenamedNote(from: known, to: otherSideLabel)
    }
}
