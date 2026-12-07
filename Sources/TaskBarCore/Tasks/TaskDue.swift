import Foundation

/// When a task is due: a calendar day and, optionally, a time of day on it.
///
/// It is a wall-clock date, not an instant. "Due on the 4th at 15:00" means 15:00 wherever the
/// person is on the 4th, which is what they meant when they set it, and it keeps every rule here
/// (overdue, "Tomorrow", the reminder) free of time zone and daylight saving arithmetic: days are
/// counted on the calendar, never as 86,400 seconds. The Gregorian calendar is always used for the
/// fields, whatever calendar the Mac displays, so a stored value means the same thing everywhere.
///
/// It is stored as text, `2026-12-04` or `2026-12-04T15:00`, so the tasks file stays easy to read
/// and to edit by hand.
public struct TaskDue: Hashable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int
    /// Minutes after midnight, or `nil` when the task is due sometime that day.
    public let minuteOfDay: Int?

    /// Nil for a date that does not exist (February 30th) or a time outside the day.
    public init?(year: Int, month: Int, day: Int, minuteOfDay: Int? = nil) {
        guard (1...9999).contains(year), (1...12).contains(month),
              (1...Self.daysInMonth(year: year, month: month)).contains(day)
        else { return nil }
        if let minuteOfDay, !(0..<Self.minutesPerDay).contains(minuteOfDay) { return nil }
        self.init(unchecked: year, month, day, minuteOfDay)
    }

    private init(unchecked year: Int, _ month: Int, _ day: Int, _ minuteOfDay: Int?) {
        self.year = year
        self.month = month
        self.day = day
        self.minuteOfDay = minuteOfDay
    }

    public static let minutesPerDay = 24 * 60

    public var hasTime: Bool { minuteOfDay != nil }

    // MARK: Calendar arithmetic

    /// Days since 1970-01-01. Two dues are `n` calendar days apart when this differs by `n`.
    public var dayNumber: Int {
        Self.daysFromCivil(year: year, month: month, day: day)
    }

    /// 0 for Sunday through 6 for Saturday.
    public var weekday: Int {
        ((dayNumber + 4) % 7 + 7) % 7
    }

    /// The same time of day, `days` calendar days later (earlier when negative).
    public func addingDays(_ days: Int) -> TaskDue {
        let (year, month, day) = Self.civilFromDays(dayNumber + days)
        return TaskDue(unchecked: year, month, day, minuteOfDay)
    }

    /// The same day, with another time of day. Nil clears the time.
    public func settingTime(_ minuteOfDay: Int?) -> TaskDue {
        guard let minuteOfDay else { return TaskDue(unchecked: year, month, day, nil) }
        let clamped = min(max(minuteOfDay, 0), Self.minutesPerDay - 1)
        return TaskDue(unchecked: year, month, day, clamped)
    }

    /// The day of `other`, keeping this one's time of day. What a quick choice such as "Tomorrow"
    /// does to a task that already has a time.
    public func settingDay(of other: TaskDue) -> TaskDue {
        TaskDue(unchecked: other.year, other.month, other.day, minuteOfDay)
    }

    /// The same day without a time.
    public var dayOnly: TaskDue { settingTime(nil) }

    /// Whether this moment is earlier than `moment`, by the clock on the wall. A due with no time is
    /// not late until its day is over; one with a time is late from the minute after it.
    public func isBefore(_ moment: TaskDue) -> Bool {
        if dayNumber != moment.dayNumber { return dayNumber < moment.dayNumber }
        guard let minuteOfDay, let other = moment.minuteOfDay else { return false }
        return minuteOfDay < other
    }

    // MARK: Now

    /// The day and minute `now` falls in, on the wall clock of `calendar`'s time zone.
    public static func current(at now: Date, calendar: Calendar) -> TaskDue {
        let parts = gregorian(in: calendar.timeZone)
            .dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return TaskDue(unchecked: parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1, minute)
    }

    /// The Gregorian date `date` falls on in `calendar`'s time zone, with no time. What a date picker returns.
    public static func day(of date: Date, calendar: Calendar) -> TaskDue {
        current(at: date, calendar: calendar).dayOnly
    }

    /// The instant at `minuteOfDay` (or this due's own time) on this day in `timeZone`. A time a clock
    /// skips for daylight saving resolves to the next one that exists, which is when the system would
    /// deliver a notification set for it.
    public func date(in timeZone: TimeZone, minuteOfDay overrideMinute: Int? = nil) -> Date? {
        let minute = overrideMinute ?? minuteOfDay ?? 0
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        parts.hour = minute / 60
        parts.minute = minute % 60
        return Self.gregorian(in: timeZone).date(from: parts)
    }

    // MARK: Storage

    /// `2026-12-04`, or `2026-12-04T15:00` with a time.
    public var storedText: String {
        let date = String(format: "%04d-%02d-%02d", year, month, day)
        guard let minuteOfDay else { return date }
        return date + String(format: "T%02d:%02d", minuteOfDay / 60, minuteOfDay % 60)
    }

    /// Reads what `storedText` writes. A file edited by hand may use a space for the `T` or add
    /// seconds, which are ignored. Anything else is not a due date.
    public init?(storedText text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let halves = trimmed.split(maxSplits: 1, omittingEmptySubsequences: false) { $0 == "T" || $0 == " " }
        guard let datePart = halves.first else { return nil }
        let numbers = datePart.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard numbers.count == 3, datePart.count == 10,
              let year = numbers[0], let month = numbers[1], let day = numbers[2]
        else { return nil }

        var minute: Int?
        if halves.count == 2 {
            let clock = halves[1].split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard clock.count == 2 || clock.count == 3, let hour = clock[0], let minutes = clock[1],
                  (0..<24).contains(hour), (0..<60).contains(minutes)
            else { return nil }
            minute = hour * 60 + minutes
        }
        self.init(year: year, month: month, day: day, minuteOfDay: minute)
    }

    // MARK: Helpers

    static func gregorian(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 2: isLeap(year) ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    private static func isLeap(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }

    // Days from the civil date to 1970-01-01 and back, for the proleptic Gregorian calendar
    // (Howard Hinnant's algorithms), so no `Calendar` is needed to count days.
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    private static func civilFromDays(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let shifted = days + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthIndex = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
        let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }
}

extension TaskDue: Codable {
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let due = TaskDue(storedText: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a due date: \(text)"))
        }
        self = due
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storedText)
    }
}
