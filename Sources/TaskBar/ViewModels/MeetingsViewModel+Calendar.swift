import Foundation
import TaskBarCore

/// Recording a meeting from the calendar: the `Record` pill beside `Join`.
extension MeetingsViewModel {
    /// A recording may start now: meetings exist on this Mac, and none is live, being set up or
    /// being summarised.
    var canRecord: Bool {
        isAvailable && phase.canStart
    }

    /// What the Record pill's tooltip says pressing it will do: the language and the preset the
    /// recording starts with, which are the Ready card's.
    var recordPillHelp: String {
        MeetingLabels.recordPillHelp(language: draft.language, presetName: selectedPreset?.name)
    }

    /// Whether the next-event strip offers `Record` for this event: it is in progress or about to
    /// start.
    func offersRecording(_ event: AgendaEvent, at now: Date) -> Bool {
        canRecord && event.offersRecording(at: now)
    }

    /// Starts recording with the event's title, and keeps the event on the meeting. The panel
    /// appears once the recording runs, as it does for every start. If it cannot start, the panel
    /// opens on the Ready card, which says why and what to do.
    func record(_ event: AgendaEvent) {
        guard canRecord else { return }
        prefillDraft(from: MeetingCalendarEvent(id: event.id, title: event.title, start: event.start, end: event.end))
        startRecording()
        Task {
            // Setting up can wait for a permission prompt, so this waits for as long as it takes.
            while phase == .preparing {
                try? await Task.sleep(for: .milliseconds(250))
            }
            if phase == .idle, startProblem != nil { openPanel(startingIfConfigured: false) }
        }
    }
}
