import SwiftUI
import TaskBarCore

/// The tasks as a Kanban board: To Do, Doing and Done, with each card's subtasks on it and the
/// picked task's details beside the columns. Any task with subtasks can be opened as a board of
/// its own.
struct TaskBoardView: View {
    @Environment(TasksViewModel.self) private var tasks
    /// The task whose subtasks the columns show; `nil` for the top level.
    @State private var boardID: UUID?
    @State private var selectedID: UUID?
    @State private var filter = ""

    init(boardID: UUID? = nil, selectedID: UUID? = nil) {
        _boardID = State(initialValue: boardID)
        _selectedID = State(initialValue: selectedID)
    }

    var body: some View {
        // A task deleted elsewhere takes the board back to the top instead of leaving it empty.
        let chain = boardID.flatMap { TaskTree.path(to: $0, in: tasks.tasks) } ?? []
        let parentID = chain.last?.id
        let selected = selectedID.flatMap { TaskTree.find($0, in: tasks.tasks) }

        VStack(spacing: 0) {
            header(chain: chain)
            if let warning = tasks.storageWarning {
                NoticeBanner(text: warning) { tasks.dismissWarning() }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }
            Divider().opacity(0.6)
            HStack(spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(TaskStatus.allCases, id: \.self) { status in
                        BoardColumn(
                            status: status,
                            parentID: parentID,
                            cards: tasks.children(of: parentID, status: status).filter(matches),
                            selectedID: $selectedID,
                            openBoard: { boardID = $0 }
                        )
                    }
                }
                .padding(12)

                if let selected {
                    Divider().opacity(0.6)
                    TaskInspector(task: selected, selectedID: $selectedID, openBoard: { boardID = $0 })
                        .id(selected.id)
                        .frame(width: 370)
                }
            }
        }
        .onAppear { tasks.refreshNow() }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func header(chain: [TaskItem]) -> some View {
        HStack(spacing: 6) {
            crumb("All tasks", isCurrent: chain.isEmpty) { boardID = nil }
            ForEach(Array(chain.enumerated()), id: \.element.id) { index, task in
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
                crumb(task.titleWithoutTags, isCurrent: index == chain.count - 1) { boardID = task.id }
            }
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease").font(.system(size: 11)).foregroundStyle(.secondary)
                TextField("Filter by title, #tag or note", text: $filter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(width: 230)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func crumb(_ title: String, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent ? .primary : .secondary)
                .lineLimit(1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A card stays when it, or any subtask below it, has the words.
    private func matches(_ task: TaskItem) -> Bool {
        let query = filter.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return task.title.localizedCaseInsensitiveContains(query)
            || task.notes.localizedCaseInsensitiveContains(query)
            || task.children.contains(where: matches)
    }
}

// MARK: - Column

private struct BoardColumn: View {
    let status: TaskStatus
    let parentID: UUID?
    let cards: [TaskItem]
    @Binding var selectedID: UUID?
    let openBoard: (UUID) -> Void

    @Environment(TasksViewModel.self) private var tasks
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(status.tint).frame(width: 8, height: 8)
                Text(status.label).font(.system(size: 12.5, weight: .semibold))
                Text("\(cards.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
            }
            .padding(.horizontal, 4)

            if status != .done {
                QuickAddField(placeholder: "Add a card", voiceID: "board-\(status.rawValue)") { title in
                    if let id = tasks.add(title: title, under: parentID), status == .doing {
                        tasks.setStatus(id, to: .doing)
                    }
                }
            }

            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(cards) { task in
                        BoardCard(task: task, selectedID: $selectedID, openBoard: openBoard)
                    }
                    if cards.isEmpty {
                        Text("Drop a card here")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                    }
                }
                .padding(.bottom, 4)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isTargeted ? status.tint.opacity(0.14) : Color.primary.opacity(0.04))
        )
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            move(items, before: nil)
        } isTargeted: { isTargeted = $0 }
    }

    private func move(_ items: [String], before target: UUID?) -> Bool {
        guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
        tasks.setStatus(id, to: status, before: target)
        return true
    }
}

// MARK: - Card

private struct BoardCard: View {
    let task: TaskItem
    @Binding var selectedID: UUID?
    let openBoard: (UUID) -> Void

    @Environment(TasksViewModel.self) private var tasks
    /// `nil` until the person opens or closes the subtasks; until then, open on what is in progress.
    @State private var expansion: Bool?
    @State private var isHovered = false
    @State private var isTargeted = false

    private var isExpanded: Bool { expansion ?? (task.status == .doing) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            summary
                .contentShape(Rectangle())
                .onTapGesture { selectedID = task.id }
                .draggable(task.id.uuidString)

            if !task.children.isEmpty { progress }

            if isExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(task.children) { child in
                        SubtaskLine(task: child, selectedID: $selectedID)
                    }
                    QuickAddField(placeholder: "New subtask", voiceID: "board-sub-\(task.id.uuidString)") { title in
                        tasks.add(title: title, under: task.id)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(alignment: .leading) {
            if task.priority != .none {
                Capsule().fill(Design.color(for: task.priority)).frame(width: 3).padding(.vertical, 8)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(
                selectedID == task.id || isTargeted ? Color.accentColor : Color.primary.opacity(0.10),
                lineWidth: selectedID == task.id || isTargeted ? 1.5 : 0.5
            )
        )
        .shadow(color: .black.opacity(isHovered ? 0.14 : 0.06), radius: isHovered ? 5 : 2, y: 1)
        .onHover { isHovered = $0 }
        .contextMenu { TaskStatusMenu(task: task, selectedID: $selectedID, openBoard: openBoard) }
        // Dropping onto a card puts the dragged one above it, in this card's column.
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init(uuidString:)), id != task.id else { return false }
            tasks.setStatus(id, to: task.status, before: task.id)
            return true
        } isTargeted: { isTargeted = $0 }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(task.titleWithoutTags)
                    .font(.system(size: 13, weight: .medium))
                    .strikethrough(task.isDone)
                    .foregroundStyle(task.isDone ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 2) {
                    if task.status != .todo { arrow("arrow.left", to: task.status == .done ? .doing : .todo) }
                    if task.status != .done { arrow("arrow.right", to: task.status.next) }
                }
                .opacity(isHovered ? 1 : 0)
            }
            if task.due != nil || !task.tags.isEmpty || task.hasNotes {
                HStack(spacing: 5) {
                    if let due = task.due { BoardDueLabel(due: due, isDone: task.isDone) }
                    ForEach(task.tags.prefix(3), id: \.self) { Chip(text: "#\($0)", tint: .accentColor) }
                    if task.hasNotes {
                        Image(systemName: "text.alignleft").font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var progress: some View {
        Button {
            expansion = !isExpanded
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                UsageBar(
                    fraction: Double(task.doneChildCount) / Double(max(task.children.count, 1)),
                    tint: task.doneChildCount == task.children.count ? .green : .accentColor,
                    height: 4
                )
                .opacity(task.doneChildCount == 0 ? 0.35 : 1)
                Text("\(task.doneChildCount)/\(task.children.count)")
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                if task.doingDescendantCount > 0 {
                    Chip(text: "\(task.doingDescendantCount) doing", tint: .blue)
                }
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isExpanded ? "Hide subtasks" : "Show subtasks")
    }

    private func arrow(_ symbol: String, to status: TaskStatus) -> some View {
        Button {
            tasks.setStatus(task.id, to: status)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Move to \(status.label)")
        .accessibilityLabel("Move to \(status.label)")
    }
}

// MARK: - Shared pieces

/// A subtask on a card or in the inspector. Its circle steps through the three statuses.
private struct SubtaskLine: View {
    let task: TaskItem
    @Binding var selectedID: UUID?

    @Environment(TasksViewModel.self) private var tasks

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button {
                tasks.setStatus(task.id, to: task.status.next)
            } label: {
                Image(systemName: task.status.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(task.status == .todo ? AnyShapeStyle(.tertiary) : AnyShapeStyle(task.status.tint))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(task.status.label). Click for \(task.status.next.label)")
            .accessibilityLabel("\(task.status.label), change to \(task.status.next.label)")

            Text(task.titleWithoutTags)
                .font(.system(size: 12))
                .strikethrough(task.isDone)
                .foregroundStyle(task.isDone ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { selectedID = task.id }

            if !task.children.isEmpty {
                Text("\(task.doneChildCount)/\(task.children.count)")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
    }
}

private struct TaskStatusMenu: View {
    let task: TaskItem
    @Binding var selectedID: UUID?
    let openBoard: (UUID) -> Void

    @Environment(TasksViewModel.self) private var tasks

    var body: some View {
        Button("Details") { selectedID = task.id }
        Button("Open as Board") { openBoard(task.id) }
        Divider()
        ForEach(TaskStatus.allCases.filter { $0 != task.status }, id: \.self) { status in
            Button("Move to \(status.label)") { tasks.setStatus(task.id, to: status) }
        }
        Menu("Priority") {
            ForEach(TaskPriority.allCases, id: \.self) { priority in
                Button(priority.label) { tasks.setPriority(task.id, to: priority) }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { tasks.delete(task.id) }
    }
}

private struct BoardDueLabel: View {
    let due: TaskDue
    let isDone: Bool

    @Environment(TasksViewModel.self) private var tasks

    var body: some View {
        let label = TaskDueLabel.make(for: due, isDone: isDone, now: tasks.now, calendar: .current, locale: .current)
        HStack(spacing: 2.5) {
            Image(systemName: "calendar").font(.system(size: 9))
            Text(label.text).monospacedDigit()
        }
        .font(.system(size: 10.5))
        .foregroundStyle(label.tone == .overdue ? AnyShapeStyle(Design.amberText) : AnyShapeStyle(.secondary))
    }
}

private extension TaskStatus {
    var tint: Color {
        switch self {
        case .todo: .secondary
        case .doing: .blue
        case .done: .green
        }
    }

    var symbol: String {
        switch self {
        case .todo: "circle"
        case .doing: "circle.lefthalf.filled"
        case .done: "checkmark.circle.fill"
        }
    }
}

// MARK: - Inspector

/// Everything about one task, beside the board: status, priority, date, subtasks and notes.
private struct TaskInspector: View {
    let task: TaskItem
    @Binding var selectedID: UUID?
    let openBoard: (UUID) -> Void

    @Environment(TasksViewModel.self) private var tasks
    @State private var title: String

    init(task: TaskItem, selectedID: Binding<UUID?>, openBoard: @escaping (UUID) -> Void) {
        self.task = task
        _selectedID = selectedID
        self.openBoard = openBoard
        _title = State(initialValue: task.title)
    }

    var body: some View {
        let chain = TaskTree.path(to: task.id, in: tasks.tasks) ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    if let parent = chain.dropLast().last {
                        Button {
                            selectedID = parent.id
                        } label: {
                            Label(parent.titleWithoutTags, systemImage: "chevron.left").lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    IconButton(symbol: "rectangle.split.3x1", help: "Open its subtasks as a board") {
                        openBoard(task.id)
                    }
                    IconButton(symbol: "xmark", help: "Close details (Esc)") { selectedID = nil }
                }

                TextField("Task title", text: $title, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1...4)
                    .onChange(of: title) { _, newValue in
                        if !newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                            tasks.rename(task.id, to: newValue)
                        }
                    }

                SegmentedControl(
                    options: TaskStatus.allCases.map { (value: $0, label: $0.label) },
                    selection: Binding(get: { task.status }, set: { tasks.setStatus(task.id, to: $0) })
                )

                section("Priority")
                SegmentedControl(
                    options: TaskPriority.allCases.map { (value: $0, label: $0.label) },
                    selection: Binding(get: { task.priority }, set: { tasks.setPriority(task.id, to: $0) })
                )

                section("Due")
                TaskDueRow(task: task).padding(.horizontal, -Design.gutter)

                section("Subtasks")
                ForEach(task.children) { child in
                    SubtaskLine(task: child, selectedID: $selectedID)
                }
                QuickAddField(placeholder: "New subtask", voiceID: "board-detail-\(task.id.uuidString)") { title in
                    tasks.add(title: title, under: task.id)
                }

                section("Notes")
                NotesEditorSection(
                    targetID: "board-notes-\(task.id.uuidString)",
                    text: Binding(
                        get: { TaskTree.find(task.id, in: tasks.tasks)?.notes ?? "" },
                        set: { tasks.setNotes(task.id, to: $0) }
                    ),
                    placeholder: "Think it through: ideas, links, decisions…"
                )
                .frame(height: 210)

                Button("Delete Task", role: .destructive) {
                    selectedID = nil
                    tasks.delete(task.id)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(.red)
            }
            .padding(14)
        }
    }

    private func section(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .kerning(0.4)
    }
}
