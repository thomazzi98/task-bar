import Foundation

/// Turns what a meeting produced into the app's own items: a task with its action items, and a
/// note holding the summary. Pure, so what lands in Tasks and Notes can be tested without a window.
public enum MeetingExport {
    /// The tag every exported parent task carries, so the meetings' tasks can be found together.
    public static let taskTag = "#meeting"

    /// The action items ticked when the list opens: the user's own. The others are theirs to add
    /// by hand, since they belong to people who have their own lists.
    public static func defaultSelection(of items: [MeetingActionItem]) -> Set<Int> {
        Set(items.indices.filter { items[$0].isMine })
    }

    /// One parent task named after the meeting, with each chosen item as a child.
    ///
    /// The owner goes in a child's title only when it is somebody else, because "Me: send the
    /// quote" in the user's own list would be noise. A due date the summary wrote as a date
    /// (`2026-12-04`, the form the summary's instructions ask for) becomes the task's due date, which
    /// the list shows on its own. One written any other way ("next week") is not guessed at: it stays
    /// in the title as written, where a list shows it. Owner, date and the time in the recording are
    /// all repeated in the notes.
    public static func task(
        for meeting: Meeting,
        items: [MeetingActionItem],
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> TaskItem {
        let name = MeetingTextTools.singleLine(meeting.displayTitle)
        let children = items.map { item in
            TaskItem(
                title: childTitle(for: item),
                notes: childNotes(for: item, meetingName: name),
                createdAt: now,
                due: dueDate(of: item)
            )
        }
        return TaskItem(
            title: "\(name) \(taskTag)",
            notes: "Action items from the meeting on \(MeetingTextTools.dateTime(meeting.startedAt, in: timeZone)).",
            createdAt: now,
            children: children
        )
    }

    static func childTitle(for item: MeetingActionItem) -> String {
        var title = item.title
        if let owner = item.owner, !item.isMine { title = "\(owner): \(title)" }
        if let due = item.due, dueDate(of: item) == nil { title += " (due \(due))" }
        return title
    }

    /// The date the summary wrote, when it is one. A calendar day needs no time zone to be read.
    static func dueDate(of item: MeetingActionItem) -> TaskDue? {
        item.due.flatMap { TaskDue(storedText: $0) }
    }

    private static func childNotes(for item: MeetingActionItem, meetingName: String) -> String {
        var lines: [String] = []
        if let owner = item.owner { lines.append("Owner: \(owner)") }
        if let due = item.due { lines.append("Due: \(due)") }
        let when = item.time.map { " at \($0)" } ?? ""
        lines.append("From \u{201C}\(meetingName)\u{201D}\(when).")
        return lines.joined(separator: "\n")
    }

    /// A note titled like the meeting, holding its summary. The document's own heading is left out
    /// since the note's title says it, but the date line stays.
    public static func note(for meeting: Meeting, summaryDocument: String, now: Date = Date()) -> Note {
        Note(
            title: MeetingTextTools.singleLine(meeting.displayTitle),
            body: MeetingSummaryParser.body(ofDocument: summaryDocument, keepingDate: true),
            kind: .note,
            createdAt: now
        )
    }
}
