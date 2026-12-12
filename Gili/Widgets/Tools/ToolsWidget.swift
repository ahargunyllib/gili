import SwiftUI
import UniformTypeIdentifiers

/// One tile in the Tools grid.
struct ToolItem: Identifiable {
    let id: String
    let title: String
    let symbol: String
    /// The file types it takes, by drop or by the file picker. Empty: it takes no files.
    var accepts: [UTType] = []
    /// The tool's own view, shown when its tile is opened, with the files given to it.
    var panel: @MainActor (_ files: [URL]) -> AnyView
}

/// Mac utilities: a grid of drop targets and buttons. Long jobs run through `JobRunner`,
/// which shows their progress in peek and pops when they finish.
@Observable
final class ToolsWidget: GiliWidget {
    nonisolated let id = "tools"
    let title = "Tools"
    let symbol = "wrench.and.screwdriver"

    let runner: JobRunner
    let downloader: MediaDownloader
    private(set) var tools: [ToolItem] = []
    /// The tool whose panel is showing, and the files it was opened with.
    private(set) var openTool: (id: String, files: [URL], opened: UUID)?

    private let storage: WidgetStorage
    private let island: Island

    var isEnabled: Bool {
        didSet {
            storage.set(isEnabled, for: "enabled")
            updateDropTab()
        }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        island = context.island
        runner = JobRunner(island: context.island)
        downloader = MediaDownloader(runner: runner)
        isEnabled = storage.bool("enabled", default: true)
        tools = makeTools()
        updateDropTab()
    }

    func start() async {}
    func stop() {}

    func page() -> some View { ToolsPage(widget: self) }

    /// Every tool, in grid order.
    private func makeTools() -> [ToolItem] {
        [
            ToolItem(id: "download", title: "Download media", symbol: "arrow.down.circle") { [downloader] _ in
                AnyView(MediaDownloaderPanel(downloader: downloader))
            },
        ]
    }

    func open(_ tool: ToolItem, files: [URL] = []) {
        openTool = (tool.id, files, UUID())
    }

    func closeTool() { openTool = nil }

    /// Drops on the Tools page go to its tiles, not to the Shelf.
    private func updateDropTab() {
        if isEnabled {
            island.pageDropTabs.insert(id)
        } else {
            island.pageDropTabs.remove(id)
        }
    }
}

private struct ToolsPage: View {
    let widget: ToolsWidget

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Group {
                if let open = widget.openTool, let tool = widget.tools.first(where: { $0.id == open.id }) {
                    ToolPanelFrame(tool: tool, close: widget.closeTool) {
                        tool.panel(open.files).id(open.opened)
                    }
                } else if widget.tools.isEmpty {
                    WidgetUnavailableView(
                        title: "No tools yet",
                        message: "Tools will show up here.",
                        symbol: "wrench.and.screwdriver"
                    )
                } else {
                    ToolGrid(tools: widget.tools) { widget.open($0, files: $1) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if !widget.runner.jobs.isEmpty {
                JobList(runner: widget.runner)
                    .frame(width: 190)
            }
        }
    }
}

private struct ToolGrid: View {
    let tools: [ToolItem]
    let open: (ToolItem, [URL]) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(tools) { tool in
                ToolTile(tool: tool) { open(tool, $0) }
            }
        }
    }
}

private struct ToolTile: View {
    let tool: ToolItem
    let open: ([URL]) -> Void
    @State private var isTargeted = false

    var body: some View {
        Button {
            open([])
        } label: {
            VStack(spacing: 6) {
                Image(systemName: tool.symbol)
                    .font(.title2)
                    .frame(height: 26)
                Text(tool.title)
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 70)
            .background(Color.white.opacity(isTargeted ? 0.22 : 0.08), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.6), lineWidth: 1.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in
            let files = ToolFiles.accepted(urls, by: tool.accepts)
            guard !files.isEmpty else { return false }
            open(files)
            return true
        } isTargeted: { isTargeted = $0 && !tool.accepts.isEmpty }
    }
}

/// A tool's panel, with a way back to the grid.
private struct ToolPanelFrame<Content: View>: View {
    let tool: ToolItem
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: close) {
                Label(tool.title, systemImage: "chevron.left")
                    .font(.callout.weight(.semibold))
            }
            .buttonStyle(.plain)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct JobList: View {
    let runner: JobRunner

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Jobs")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if runner.jobs.contains(where: { $0.state != .running }) {
                    Button("Clear") { runner.clearFinished() }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(runner.jobs) { job in
                        JobRow(job: job, runner: runner)
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

private struct JobRow: View {
    let job: Job
    let runner: JobRunner

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: job.symbol)
                .frame(width: 16)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                status
            }
            Spacer(minLength: 0)
            trailing
        }
    }

    @ViewBuilder private var status: some View {
        switch job.state {
        case .running:
            if let progress = job.progress {
                ProgressView(value: progress).controlSize(.mini)
            } else {
                Text("Working…").font(.caption2).foregroundStyle(.secondary)
            }
        case .done(let outputs):
            Text(outputs.first?.lastPathComponent ?? "Done")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        case .failed(let message):
            Text(message)
                .font(.caption2).foregroundStyle(.red).lineLimit(2)
                .help(message)
        case .cancelled:
            Text("Cancelled").font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var trailing: some View {
        switch job.state {
        case .running:
            Button { job.cancel() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Stop")
        case .done(let outputs) where !outputs.isEmpty:
            Button { runner.reveal(outputs) } label: { Image(systemName: "magnifyingglass.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Show in Finder")
        default:
            EmptyView()
        }
    }
}

/// Helpers for the files a tool is given.
enum ToolFiles {
    /// The files that match one of `types`.
    static func accepted(_ urls: [URL], by types: [UTType]) -> [URL] {
        urls.filter { url in
            guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return types.contains { type.conforms(to: $0) }
        }
    }

    /// Asks for files with the open panel. Gili has no Dock icon, so it activates first.
    static func choose(_ types: [UTType], multiple: Bool = true, completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = multiple
        panel.canChooseDirectories = false
        NSApp.activate()
        panel.begin { response in
            guard response == .OK else { return }
            completion(panel.urls)
        }
    }
}
