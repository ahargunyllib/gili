import Foundation

/// One to-do.
nonisolated struct TaskItem: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var createdAt: Date
    /// When it was ticked, or nil while it's open.
    var doneAt: Date?

    var isDone: Bool { doneAt != nil }
}

/// The to-do list, saved as `tasks.json` in the widget's folder.
@Observable
final class TasksService {
    /// Every task, in the order it was added.
    private(set) var items: [TaskItem] = []
    /// Undo for the last task or tasks taken off the list.
    let undo = UndoOffer()
    var draft = ""

    private let fileURL: URL
    private let now: () -> Date

    init(directory: URL, now: @escaping () -> Date = { .now }) {
        fileURL = directory.appending(path: "tasks.json")
        self.now = now
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([TaskItem].self, from: data) {
            items = saved
        }
    }

    /// Open tasks in the order they were added, then done ones, the latest done last.
    var ordered: [TaskItem] {
        Self.ordered(items)
    }

    static func ordered(_ items: [TaskItem]) -> [TaskItem] {
        let open = items.filter { !$0.isDone }
        let done = items.filter(\.isDone).sorted { ($0.doneAt ?? .distantPast) < ($1.doneAt ?? .distantPast) }
        return open + done
    }

    /// "2/5": tasks ticked today out of today's tasks, which are the open ones plus those.
    var todayCount: (done: Int, total: Int) {
        let calendar = Calendar.current
        let today = now()
        let doneToday = items.filter { $0.doneAt.map { calendar.isDate($0, inSameDayAs: today) } ?? false }.count
        let open = items.filter { !$0.isDone }.count
        return (doneToday, doneToday + open)
    }

    /// Adds the draft as a task and empties the field. Blank drafts add nothing.
    func addDraft() {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        guard !title.isEmpty else { return }
        Usage.record("tasks", "Add a task")
        items.append(TaskItem(title: title, createdAt: now()))
        save()
    }

    func toggle(_ item: TaskItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].doneAt = items[index].isDone ? nil : now()
        if items[index].isDone { Usage.record("tasks", "Tick a task") }
        save()
    }

    func remove(_ item: TaskItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items.remove(at: index)
        save()
        undo.offer("Removed “\(item.title)”") { [weak self] in
            guard let self, !items.contains(where: { $0.id == item.id }) else { return }
            items.insert(item, at: min(index, items.count))
            save()
        }
    }

    /// Takes every done task off the list, with Undo.
    func clearDone() {
        let before = items
        let done = items.filter(\.isDone)
        guard !done.isEmpty else { return }
        items.removeAll(where: \.isDone)
        save()
        undo.offer("Cleared \(done.count) done \(done.count == 1 ? "task" : "tasks")") { [weak self] in
            guard let self else { return }
            // Each cleared task goes back to its old place. Tasks still on the list keep any
            // change made since, and tasks added since stay at the end.
            let current = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            let cleared = Set(done.map(\.id))
            let earlier = Set(before.map(\.id))
            items = before.compactMap { current[$0.id] ?? (cleared.contains($0.id) ? $0 : nil) }
                + items.filter { !earlier.contains($0.id) }
            save()
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: fileURL, options: .atomic)
    }
}
