import Foundation

/// The meetings of one calendar day, as the history list groups them.
public struct MeetingDayGroup<Item: Sendable>: Sendable {
    /// Midnight at the start of the day.
    public var day: Date
    /// "Today", "Yesterday" or "Fri 27 Nov".
    public var title: String
    public var items: [Item]
}

/// What the history list and the detail header say about a meeting, in words.
///
/// Dates are written in fixed English patterns (`Fri 27 Nov`, `14:30`) rather than the user's
/// regional format, like the default title of a meeting, so a row reads the same as the title
/// it was given.
public enum MeetingHistory {
    /// Groups `items` by the day they started, newest day first. Items keep their given order
    /// inside a day, so a list that is already newest-first stays that way.
    public static func groups<Item: Sendable>(
        _ items: [Item],
        startedAt: (Item) -> Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [MeetingDayGroup<Item>] {
        var order: [Date] = []
        var byDay: [Date: [Item]] = [:]
        for item in items {
            let day = calendar.startOfDay(for: startedAt(item))
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(item)
        }
        return order.sorted(by: >).map { day in
            MeetingDayGroup(day: day, title: dayTitle(day, now: now, calendar: calendar), items: byDay[day] ?? [])
        }
    }

    /// "Today", "Yesterday", or `Fri 27 Nov`; the year is added for a day in another year.
    public static func dayTitle(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return format(date, sameYear ? "EEE d MMM" : "EEE d MMM yyyy", calendar: calendar)
    }

    /// `14:30`.
    public static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        format(date, "HH:mm", calendar: calendar)
    }

    /// `35 s`, `42 min`, `1 h 5 min`. Nothing for a meeting with no length, which has nothing to say.
    public static func duration(_ seconds: TimeInterval) -> String? {
        guard seconds.isFinite, seconds >= 1 else { return nil }
        if seconds < 60 { return "\(Int(seconds)) s" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// When an interrupted meeting stopped: its recorded end, or its start plus what was recorded
    /// when nothing noted the end (the app crashed).
    public static func interruptedAt(_ meeting: Meeting) -> Date {
        meeting.endedAt ?? meeting.startedAt.addingTimeInterval(meeting.transcript.durationSeconds)
    }

    /// The line under a row's title: `14:30 · 42 min`, or `14:30 · Interrupted at 14:52`.
    public static func rowDetail(for meeting: Meeting, calendar: Calendar = .current) -> String {
        var parts = [clock(meeting.startedAt, calendar: calendar)]
        switch meeting.state {
        case .interrupted:
            parts.append("Interrupted at \(clock(interruptedAt(meeting), calendar: calendar))")
        case .recording:
            parts.append("Not finished")
        default:
            if let length = duration(meeting.transcript.durationSeconds) { parts.append(length) }
        }
        return parts.joined(separator: " · ")
    }

    /// The line under the title of a meeting's detail: `Fri 27 Nov · 14:30 · 42 min · PT · Client
    /// call`. Each part is left out when the meeting has nothing to put there. What Claude
    /// processed for it is not part of the line: it is in the tooltip (`tokenText`).
    public static func headerLine(for meeting: Meeting, calendar: Calendar = .current) -> String {
        var parts = [format(meeting.startedAt, "EEE d MMM", calendar: calendar), clock(meeting.startedAt, calendar: calendar)]
        if let length = duration(meeting.transcript.durationSeconds) { parts.append(length) }
        parts.append(meeting.spokenLanguage.shortLabel)
        if let preset = meeting.preset?.name, !preset.isEmpty { parts.append(preset) }
        return parts.joined(separator: " · ")
    }

    /// `12K tokens` for everything the meeting's Claude session processed, or nil before it ran.
    public static func tokenText(for usage: MeetingUsage) -> String? {
        let total = usage.inputTokens + usage.outputTokens + usage.cacheReadTokens + usage.cacheWriteTokens
        return total > 0 ? "\(Formatting.compact(total)) tokens" : nil
    }

    private static func format(_ date: Date, _ pattern: String, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

/// What search needs to know about a meeting: enough to find it by name, by the other side or by
/// the start of its summary.
public struct MeetingSearchDocument: Identifiable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var otherParty: String
    /// The start of the summary, as `meeting.json` keeps it for lists.
    public var preview: String

    public init(id: String, title: String, otherParty: String = "", preview: String = "") {
        self.id = id
        self.title = title
        self.otherParty = otherParty
        self.preview = preview
    }

    /// Every word of `query` appears in the title, the other side's name or the preview.
    public func matches(_ query: String) -> Bool {
        let terms = Search.terms(in: query)
        guard !terms.isEmpty else { return true }
        return Search.matches([title, otherParty, preview].joined(separator: "\n"), terms)
    }
}
