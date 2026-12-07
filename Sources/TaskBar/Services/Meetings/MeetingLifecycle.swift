import AppKit
import TaskBarCore

/// What a live meeting does when the Mac sleeps and wakes, and what quitting the app does to it.
///
/// Sleep pauses the recording; a short sleep resumes it on wake and a long one leaves it paused
/// (`SleepWakePolicy` decides). Quitting while a meeting records asks once whether to stop and save
/// it, so the transcript is closed properly and not left as "interrupted". Everything else is
/// `MeetingsViewModel`'s.
@MainActor
final class MeetingLifecycle {
    /// The longest quitting waits for a meeting to be saved. After that the app quits anyway, and
    /// `shutdown()` closes the journal, which is complete up to that moment.
    private static let saveTimeout: Duration = .seconds(10)

    private weak var meetings: MeetingsViewModel?
    /// Something else to finish before the app quits, once the meeting is saved. Set by the app
    /// environment: a screen recording that is not the meeting's own.
    var alsoBeforeQuitting: (@MainActor () async -> Void)?
    private var policy = SleepWakePolicy()
    private var observers: [NSObjectProtocol] = []
    private var resumeTask: Task<Void, Never>?
    /// The system is shutting down or logging out. Nobody can answer a question then, and
    /// asking would hold the shutdown up.
    private var isSystemQuitting = false

    /// Starts watching. The observers live as long as the app does, so they are never removed.
    func start(meetings: MeetingsViewModel) {
        self.meetings = meetings
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.willSleep() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.didWake() }
            },
            center.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isSystemQuitting = true }
            }
        ]
    }

    // MARK: Sleep and wake

    private func willSleep() {
        guard let meetings, policy.willSleep(phase: meetings.phase, at: Date()) else { return }
        resumeTask?.cancel()
        meetings.togglePause()
        Log.meeting.info("meeting paused for sleep")
    }

    private func didWake() {
        switch policy.didWake(at: Date()) {
        case .nothing:
            return
        case .stayPaused(let asleepFor):
            // A lid closed at the end of a call and opened the next morning: recording again by
            // itself would be a recording nobody asked for. The panel and the menu bar say it is paused.
            resumeTask?.cancel()
            meetings?.leftPausedAfterLongSleep(asleepFor)
            Log.meeting.info("meeting left paused after a long sleep")
        case .resume:
            resumeTask?.cancel()
            resumeTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(SleepWakePolicy.resumeDelay))
                guard !Task.isCancelled, let self, let meetings = self.meetings else { return }
                if self.policy.resumeIsDue(phase: meetings.phase) {
                    meetings.togglePause()
                    Log.meeting.info("meeting resumed after wake")
                }
            }
        }
    }

    // MARK: Quitting

    /// Whether the app may quit now. With a meeting recording it asks once, "Stop and save it?":
    /// yes stops the recording, saves the transcript and then quits; no keeps recording.
    func shouldTerminate() -> NSApplication.TerminateReply {
        guard let meetings, meetings.phase.isLive else { return .terminateNow }
        // A shutdown cannot wait for an answer. The journal is closed on the way out and the
        // meeting is marked interrupted, which the history offers to summarise.
        guard !isSystemQuitting else { return .terminateNow }

        let alert = NSAlert()
        alert.messageText = "A meeting is being recorded."
        alert.informativeText = "Stop and save it before TaskBar quits?"
        alert.addButton(withTitle: "Stop and Save")
        alert.addButton(withTitle: "Keep Recording")
        // The app has no window of its own to show the question from.
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }

        let replier = TerminationReplier()
        Task { @MainActor in
            await Self.stopAndSave(meetings)
            // A screen recording of its own, started before the meeting, is finished before the app goes too.
            await self.alsoBeforeQuitting?()
            replier.reply()
        }
        Task { @MainActor in
            try? await Task.sleep(for: Self.saveTimeout)
            replier.reply()
        }
        return .terminateLater
    }

    /// Ends the recording and writes what is worth keeping, without a summary: quitting should
    /// not wait for Claude. The history offers to summarise the meeting later.
    private static func stopAndSave(_ meetings: MeetingsViewModel) async {
        guard let session = meetings.session, meetings.phase.isLive else { return }
        let end = await meetings.endRecording(of: session)
        if end.verdict == .discard {
            await session.discard()
        } else {
            await session.finish()
        }
    }
}

/// Tells the system, once, that the app may quit.
@MainActor
private final class TerminationReplier {
    private var hasReplied = false

    func reply() {
        guard !hasReplied else { return }
        hasReplied = true
        NSApp.reply(toApplicationShouldTerminate: true)
    }
}
