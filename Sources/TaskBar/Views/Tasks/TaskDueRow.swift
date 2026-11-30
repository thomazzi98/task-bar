import SwiftUI
import TaskBarCore

/// The due date of the task being shown: quick choices, a calendar for any other day, an optional
/// time, and one line saying what will happen about the reminder. Light on purpose: a menu bar
/// popover, not a calendar app.
struct TaskDueRow: View {
    let task: TaskItem

    @Environment(TasksViewModel.self) private var tasks
    @Environment(SettingsStore.self) private var settings
    @State private var isPickingDate = false

    private var calendar: Calendar { .current }
    private var locale: Locale { .current }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            dayChoices
            if isPickingDate { dayPicker }
            if let due = task.due {
                timeLine(for: due)
                problemLine(for: due)
            }
        }
        .padding(.horizontal, Design.gutter)
        .padding(.bottom, 8)
        .onAppear {
            tasks.refreshNow()
            // The person may have changed the notification settings of the Mac since the last look.
            tasks.refreshReminderAvailability?()
        }
        .animation(.easeOut(duration: 0.14), value: isPickingDate)
    }

    // MARK: Day

    private var dayChoices: some View {
        HStack(spacing: 5) {
            Image(systemName: "calendar")
                .font(.system(size: 11))
                .foregroundStyle(task.due == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                .frame(width: 14)
            ForEach(TaskDueShortcut.allCases, id: \.self) { shortcut in
                DueChip(title: shortcut.title, isSelected: isSelected(shortcut)) {
                    isPickingDate = false
                    tasks.setDue(task.id, shortcut: shortcut)
                }
            }
            DueChip(title: pickerTitle, isSelected: isPickingDate || hasPickedDay) {
                isPickingDate.toggle()
            }
            Spacer(minLength: 0)
            if task.due != nil {
                Button {
                    isPickingDate = false
                    tasks.setDue(task.id, to: nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear the due date")
                .accessibilityLabel("Clear the due date")
            }
        }
    }

    private func isSelected(_ shortcut: TaskDueShortcut) -> Bool {
        guard let due = task.due else { return false }
        return shortcut.matches(due, now: tasks.now, calendar: calendar)
    }

    /// A day that none of the quick choices means, so the calendar chip says it.
    private var hasPickedDay: Bool {
        guard let due = task.due else { return false }
        return !TaskDueShortcut.allCases.contains { $0.matches(due, now: tasks.now, calendar: calendar) }
    }

    private var pickerTitle: String {
        guard let due = task.due, hasPickedDay else { return "Pick date" }
        let year = TaskDue.current(at: tasks.now, calendar: calendar).year
        return TaskDueLabel.fullDayText(for: due, currentYear: year, locale: locale)
    }

    private var dayPicker: some View {
        DatePicker(
            "Due date",
            selection: Binding(
                get: { task.due?.date(in: calendar.timeZone, minuteOfDay: 12 * 60) ?? tasks.now },
                set: { date in
                    tasks.setDueDay(task.id, to: date)
                    isPickingDate = false
                }
            ),
            displayedComponents: .date
        )
        .datePickerStyle(.graphical)
        .labelsHidden()
        .padding(6)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.045)))
        .transition(.opacity)
    }

    // MARK: Time

    private func timeLine(for due: TaskDue) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "clock")
                .font(.system(size: 11))
                .foregroundStyle(due.hasTime ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                .frame(width: 14)
            if let minute = due.minuteOfDay {
                DatePicker(
                    "Due time",
                    selection: Binding(
                        get: { TaskDue.pickerDate(minuteOfDay: minute, timeZone: calendar.timeZone) },
                        set: { date in
                            tasks.setDueTime(task.id, minuteOfDay: TaskDue.minuteOfDay(ofPickerDate: date, timeZone: calendar.timeZone))
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
                .datePickerStyle(.field)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                Button {
                    tasks.setDueTime(task.id, minuteOfDay: nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove the time")
                .accessibilityLabel("Remove the time")
            } else {
                DueChip(title: "Add time", isSelected: false) {
                    tasks.setDueTime(
                        task.id,
                        minuteOfDay: TaskDue.suggestedMinute(on: due, now: tasks.now, calendar: calendar)
                    )
                }
            }
            Spacer(minLength: 8)
            status(for: due)
        }
    }

    /// The short word at the right of the time line: late, or what the reminder will do. A problem
    /// with the reminder is longer and has a line of its own below.
    @ViewBuilder
    private func status(for due: TaskDue) -> some View {
        if isOverdue(due) {
            Text("Overdue")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Design.amberText)
        } else if let note = reminderNote(for: due), !note.isProblem {
            HStack(spacing: 4) {
                Image(systemName: "bell").font(.system(size: 10))
                Text(note.text).lineLimit(1)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
    }

    private func isOverdue(_ due: TaskDue) -> Bool {
        TaskDueLabel.make(for: due, isDone: task.isDone, now: tasks.now, calendar: calendar, locale: locale).tone == .overdue
    }

    // MARK: Reminder

    private func reminderNote(for due: TaskDue) -> TaskReminderNote? {
        let availability = settings.remindsOfDueTasks ? tasks.reminderAvailability : .off
        return TaskReminderNote.make(
            for: due, isDone: task.isDone, availability: availability,
            settings: settings.taskReminderSettings, now: tasks.now, calendar: calendar, locale: locale
        )
    }

    /// What stops the reminder, in full, when there is something for the person to do about it.
    @ViewBuilder
    private func problemLine(for due: TaskDue) -> some View {
        if let note = reminderNote(for: due), note.isProblem {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "bell.slash")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Design.amberText)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.text)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if note.offersSystemSettings {
                        Button("Open System Settings") {
                            Opener.openSystemSettings(pane: "com.apple.Notifications-Settings.extension")
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// A small pill that picks one of the due row's choices, filled when it is the one in use.
private struct DueChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .background(
                    Capsule().fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(isHovered ? 0.09 : 0.055))
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
