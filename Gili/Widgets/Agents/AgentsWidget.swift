import SwiftUI

/// T3 Code agents: what's running, what finished today, and which one waits on me.
@Observable
final class AgentsWidget: GiliWidget {
    nonisolated let id = "agents"
    let title = "Agents"
    let symbol = "sparkles.rectangle.stack"

    let service: AgentsService
    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        service = AgentsService(storage: storage, island: context.island)
    }

    func start() async { service.start() }
    func stop() { service.stop() }

    var peekPriority: Int { PeekPriority.agentNeedsYou }

    var peek: PeekContent? {
        guard service.waiting != nil else { return nil }
        return PeekContent {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(.orange)
        } trailing: {
            Text("Needs you")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    func page() -> some View { AgentsPage(service: service) }
    func settings() -> some View { AgentsSettings(service: service) }
}

private struct AgentsPage: View {
    let service: AgentsService

    var body: some View {
        if let problem = service.problem {
            WidgetUnavailableView(title: "Agents unavailable", message: problem, symbol: symbol)
        } else if service.projects.isEmpty {
            WidgetUnavailableView(
                title: "No projects yet",
                message: "Add a T3 Code project folder in Settings.",
                symbol: symbol
            )
        } else if service.rows.isEmpty {
            WidgetUnavailableView(
                title: "Nothing today",
                message: service.lastUpdated == nil ? "Checking T3 Code…" : "No agent has run today.",
                symbol: symbol
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(service.rows) { row in
                        AgentRow(row: row) { service.open(row.thread) }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private var symbol: String { "sparkles.rectangle.stack" }
}

private struct AgentRow: View {
    let row: AgentsService.Row
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                status
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.thread.title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(row.thread.link == nil)
    }

    @ViewBuilder private var status: some View {
        if row.needsYou {
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
        } else if row.thread.isRunning {
            ProgressView().controlSize(.small)
        } else if row.thread.status == "completed" {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            Image(systemName: "stop.circle").foregroundStyle(.secondary)
        }
    }

    private var detail: String {
        let state = row.needsYou ? "Needs you" : row.thread.isRunning ? "Running" : row.thread.status.capitalized
        guard let updated = row.thread.updated, !row.thread.isRunning else { return "\(row.project) · \(state)" }
        return "\(row.project) · \(state) \(updated.formatted(.relative(presentation: .named)))"
    }
}

private struct AgentsSettings: View {
    @Bindable var service: AgentsService

    var body: some View {
        ForEach(service.projects, id: \.self) { project in
            HStack {
                Text((project as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("Remove") { service.projects.removeAll { $0 == project } }
            }
        }
        Button("Add project folder…", action: choose)
        Text("T3 Code lists threads one project at a time, so pick each project folder to watch. Gili reads threads through ~/.t3/bin/t3 and never changes them.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !service.projects.contains(url.path) {
            service.projects.append(url.path)
        }
        Task { await service.refresh() }
    }
}

extension AgentsWidget {
    func loadSample() { service.loadSample() }
}
