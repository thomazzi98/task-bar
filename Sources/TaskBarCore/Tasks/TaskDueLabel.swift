import Foundation

/// The short text a task row shows for its due date, and whether it is late.
///
/// Days are counted on the calendar from the wall clock, so a day that is 23 or 25 hours long, or
/// midnight itself, cannot make "Tomorrow" say "Today". Weekday, month and time follow the locale,
/// which is what decides 12 or 24 hours.
public struct TaskDueLabel: Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        case normal
        /// Late, and the task is still open. The row draws it in the warning colour.
        case overdue
    }

    public var text: String
    public var tone: Tone

    /// How far each side of today the label names the day by its relative name or weekday, before
    /// it gives the date. A week's worth: "Fri" is never ambiguous.
    static let relativeDays = 6

    /// - Parameters:
    ///   - isDone: A finished task is never late, whatever its date.
    ///   - calendar: Only its time zone is used.
    public static func make(
        for due: TaskDue,
        isDone: Bool,
        now: Date,
        calendar: Calendar,
        locale: Locale
    ) -> TaskDueLabel {
        let current = TaskDue.current(at: now, calendar: calendar)
        let offset = due.dayNumber - current.dayNumber
        var text = dayText(for: due, offset: offset, currentYear: current.year, locale: locale)
        // A time is worth showing for what is still ahead. "3 days ago 15:00" is only noise.
        if let minute = due.minuteOfDay, offset >= 0 {
            text += " " + timeText(minuteOfDay: minute, locale: locale)
        }
        return TaskDueLabel(text: text, tone: !isDone && due.isBefore(current) ? .overdue : .normal)
    }

    // MARK: Pieces

    /// "Today", "Tomorrow", "Yesterday", the weekday for the next six days, "3 days ago" for the
    /// last six, and the date for anything further.
    static func dayText(for due: TaskDue, offset: Int, currentYear: Int, locale: Locale) -> String {
        switch offset {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...relativeDays: return format(due, locale: locale) { $0.weekday(.abbreviated) }
        case -relativeDays ... -2: return "\(-offset) days ago"
        default:
            return format(due, locale: locale) {
                due.year == currentYear ? $0.month(.abbreviated).day() : $0.month(.abbreviated).day().year()
            }
        }
    }

    /// The time of day as the locale writes it: `15:00`, or `3:00 PM` where the clock has twelve hours.
    public static func timeText(minuteOfDay: Int, locale: Locale) -> String {
        let reference = Date(timeIntervalSince1970: TimeInterval(minuteOfDay * 60))
        let style = Date.FormatStyle(
            date: .omitted, time: .shortened, locale: locale,
            calendar: TaskDue.gregorian(in: .gmt), timeZone: .gmt
        )
        return reference.formatted(style)
    }

    /// "Fri, Dec 18", for the chip that shows a date picked by hand.
    public static func fullDayText(for due: TaskDue, currentYear: Int, locale: Locale) -> String {
        format(due, locale: locale) {
            let style = $0.weekday(.abbreviated).month(.abbreviated).day()
            return due.year == currentYear ? style : style.year()
        }
    }

    /// Formats the day of `due` with the fields `build` picks. The instant is noon in GMT, formatted
    /// in GMT, so no zone can move it to another day.
    private static func format(
        _ due: TaskDue,
        locale: Locale,
        _ build: (Date.FormatStyle) -> Date.FormatStyle
    ) -> String {
        guard let noon = due.date(in: .gmt, minuteOfDay: 12 * 60) else { return due.storedText }
        let base = Date.FormatStyle(locale: locale, calendar: TaskDue.gregorian(in: .gmt), timeZone: .gmt)
        return noon.formatted(build(base))
    }
}
