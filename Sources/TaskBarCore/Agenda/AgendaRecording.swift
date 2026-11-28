import Foundation

extension AgendaEvent {
    /// How long before an event starts it can already be recorded from the calendar: a call is
    /// often joined a few minutes early.
    public static let recordingLeadTime: TimeInterval = 5 * 60

    /// Whether the calendar offers to record this event at `date`: it is in progress, or starts
    /// within five minutes. An all-day event is a banner, not a conversation.
    public func offersRecording(at date: Date) -> Bool {
        !isAllDay && date >= start.addingTimeInterval(-Self.recordingLeadTime) && date < end
    }

    /// The event a recording started at `date` belongs to, whichever way it was started (the Record
    /// pill, the panel's shortcut, the Meetings tab): among `events`, the ones that offer recording
    /// at `date`, the one that started last. With two calls overlapping, the newer is the one the
    /// person has just joined.
    ///
    /// It looks at the whole list, not at the strip's "next event", which is only worked out when
    /// the popover is shown or the calendar changes and can be hours old: a Mac that has run since
    /// morning would otherwise find the ten o'clock event over and name a two o'clock call by the time.
    public static func eventToRecord(in events: [AgendaEvent], at date: Date) -> AgendaEvent? {
        events
            .filter { $0.offersRecording(at: date) }
            .max { $0.start < $1.start }
    }
}
