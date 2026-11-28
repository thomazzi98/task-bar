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
}
