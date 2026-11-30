import Foundation

/// The quick choices the task's due row and the list row's menu offer.
public enum TaskDueShortcut: CaseIterable, Sendable {
    case today, tomorrow, nextWeek

    public var title: String {
        switch self {
        case .today: "Today"
        case .tomorrow: "Tomorrow"
        case .nextWeek: "Next week"
        }
    }

    /// The day this choice means from `current`, with no time.
    ///
    /// Next week is the coming Monday, in every locale: a task put off to "next week" is meant for
    /// when the working week starts, and a Sunday-first calendar would make it a Sunday. On a Sunday
    /// that is tomorrow, and on a Monday a week from today.
    public func day(from current: TaskDue) -> TaskDue {
        switch self {
        case .today:
            return current.dayOnly
        case .tomorrow:
            return current.addingDays(1).dayOnly
        case .nextWeek:
            let untilMonday = (1 - current.weekday + 7) % 7
            return current.addingDays(untilMonday == 0 ? 7 : untilMonday).dayOnly
        }
    }

    /// What the task would be due with this choice picked: its day, and the time it already has.
    public func applying(to existing: TaskDue?, now: Date, calendar: Calendar) -> TaskDue {
        let day = day(from: TaskDue.current(at: now, calendar: calendar))
        guard let existing else { return day }
        return existing.settingDay(of: day)
    }

    /// Whether `due` is the day this choice means, for highlighting the one in use.
    public func matches(_ due: TaskDue, now: Date, calendar: Calendar) -> Bool {
        day(from: TaskDue.current(at: now, calendar: calendar)).dayNumber == due.dayNumber
    }
}

extension TaskDue {
    /// The time that "Add time" starts from: 09:00, or on today's date, if 09:00 has passed, the
    /// next full hour, so the time offered is never already over.
    public static func suggestedMinute(on day: TaskDue, now: Date, calendar: Calendar) -> Int {
        let morning = 9 * 60
        let current = TaskDue.current(at: now, calendar: calendar)
        guard day.dayNumber == current.dayNumber, let minute = current.minuteOfDay, minute >= morning else {
            return morning
        }
        return min((minute / 60 + 1) * 60, minutesPerDay - 1)
    }
}

extension TaskDue {
    /// The day a time-of-day picker is given, so that a day when the clocks change cannot move the time
    /// it holds (the same clock minute exists every day but one).
    private static let pickerDay = TaskDue(year: 2001, month: 1, day: 15)

    /// The date a time picker shows for `minuteOfDay`.
    public static func pickerDate(minuteOfDay: Int, timeZone: TimeZone) -> Date {
        pickerDay?.date(in: timeZone, minuteOfDay: min(max(minuteOfDay, 0), minutesPerDay - 1)) ?? Date()
    }

    /// The minute a time picker's date stands for, read in the same time zone it was built in.
    public static func minuteOfDay(ofPickerDate date: Date, timeZone: TimeZone) -> Int {
        current(at: date, calendar: gregorian(in: timeZone)).minuteOfDay ?? 0
    }
}
