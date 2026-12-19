import SwiftUI

/// A small to-do list: type a task and press Enter, tick it off, clear the done ones.
@Observable
final class TasksWidget: GiliWidget {
    nonisolated let id = "tasks"
    let title = "Tasks"
    let symbol = "checklist"

    let service: TasksService
    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        service = TasksService(directory: storage.directory)
    }

    func start() async {}
    func stop() {}

    func page() -> some View { TasksPage(service: service) }
}

private struct TasksPage: View {
    @Bindable var service: TasksService
    @FocusState private var isFocused: Bool

    var body: some View {
        let tasks = service.ordered
        let count = service.todayCount

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle")
                    .foregroundStyle(.secondary)
                TextField("Add a task, then press Enter", text: $service.draft)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit {
                        service.addDraft()
                        isFocused = true
                    }
            }
            .font(.body)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

            if tasks.isEmpty {
                Text("Nothing to do. Add a task above.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(tasks) { task in
                            TaskRow(task: task) { service.toggle(task) } remove: { service.remove(task) }
                        }
                    }
                    .animation(.smooth(duration: 0.25), value: tasks.map(\.id))
                }
                .scrollIndicators(.never)
                HStack {
                    Text("\(count.done)/\(count.total) today")
                        .monospacedDigit()
                    Spacer()
                    if tasks.contains(where: \.isDone) {
                        Button("Clear done") { service.clearDone() }
                            .buttonStyle(.plain)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .undoBar(service.undo)
        .onAppear { isFocused = true }
    }
}

private struct TaskRow: View {
    let task: TaskItem
    let toggle: () -> Void
    let remove: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(task.isDone ? .green : .secondary)
                    .font(.system(size: 15))
            }
            .buttonStyle(.plain)
            Text(task.title)
                .strikethrough(task.isDone)
                .foregroundStyle(task.isDone ? .secondary : .primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if isHovered {
                Button(action: remove) {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove the task")
            }
        }
        .font(.callout)
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}
