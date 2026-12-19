import SwiftUI
import UniformTypeIdentifiers

/// One tile in the Tools grid.
struct ToolItem: Identifiable {
    let id: String
    let title: String
    let symbol: String
    /// The file types it takes, by drop or by the file picker. Empty: it takes no files.
    var accepts: [UTType] = []
    /// True when it also takes a dropped web link, which `receive` then gets.
    var takesLinks = false
    /// Takes the files dropped on the tile. Its state lives in a model, not the view,
    /// because the page goes away whenever the island closes.
    var receive: @MainActor ([URL]) -> Void = { _ in }
    /// Set for a tool that runs at once on click, instead of opening a panel.
    var action: (@MainActor () -> Void)?
    /// The tool's own view, shown when its tile is opened.
    var panel: @MainActor () -> AnyView = { AnyView(EmptyView()) }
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
    let merge: FileBatch
    let imagesToPDF: FileBatch
    let compress: FileBatch
    let extract: FileBatch
    let imageConvert = ImageConvertModel()
    let videoConvert = VideoConvertModel()
    let screen: ScreenHelpers
    /// The quality for Compress PDF, from 0 to 1.
    var compressQuality = 0.6
    /// The pages for Extract pages, like "3-5, 8".
    var extractPages = ""
    private(set) var tools: [ToolItem] = []
    /// The id of the tool whose panel is showing.
    private(set) var openTool: String?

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
        screen = ScreenHelpers(island: context.island, storage: storage)
        merge = FileBatch(types: [.pdf])
        imagesToPDF = FileBatch(types: [.image])
        compress = FileBatch(types: [.pdf], single: true)
        extract = FileBatch(types: [.pdf], single: true)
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
            ToolItem(id: "download", title: "Download media", symbol: "arrow.down.circle", takesLinks: true, receive: { [downloader] links in
                downloader.receive(links[0])
            }, panel: { [downloader] in
                AnyView(MediaDownloaderPanel(downloader: downloader))
            }),
            batchTool("merge", "Merge PDFs", "doc.on.doc", merge) { [unowned self] in
                AnyView(MergePDFPanel(tools: self))
            },
            batchTool("images-to-pdf", "Images to PDF", "photo.on.rectangle", imagesToPDF) { [unowned self] in
                AnyView(ImagesToPDFPanel(tools: self))
            },
            batchTool("compress-pdf", "Compress PDF", "arrow.down.right.and.arrow.up.left", compress) { [unowned self] in
                AnyView(CompressPDFPanel(tools: self))
            },
            batchTool("extract-pages", "Extract pages", "doc.text.magnifyingglass", extract) { [unowned self] in
                AnyView(ExtractPagesPanel(tools: self))
            },
            batchTool("convert-image", "Convert image", "photo", imageConvert.batch) { [unowned self] in
                AnyView(ImageConvertPanel(tools: self, model: imageConvert))
            },
            batchTool("convert-video", "Convert video", "film", videoConvert.batch) { [unowned self] in
                AnyView(VideoConvertPanel(tools: self, model: videoConvert))
            },
            // Screen helpers run at once on click. A dropped image is read instead of the screen.
            ToolItem(
                id: "copy-text", title: "Copy text from screen", symbol: "text.viewfinder", accepts: [.image],
                receive: { [screen] files in Task { await screen.copyText(in: files[0]) } },
                action: { [screen] in screen.copyTextFromScreen() }
            ),
            ToolItem(
                id: "read-qr", title: "Read QR code", symbol: "qrcode.viewfinder", accepts: [.image],
                receive: { [screen] files in Task { await screen.readQR(in: files[0]) } },
                action: { [screen] in screen.readQRFromScreen() }
            ),
            ToolItem(id: "color-picker", title: "Pick a color", symbol: "eyedropper", panel: { [screen] in
                AnyView(ColorPickerPanel(helpers: screen))
            }),
        ]
    }

    private func batchTool(
        _ id: String, _ title: String, _ symbol: String, _ batch: FileBatch,
        panel: @escaping @MainActor () -> AnyView
    ) -> ToolItem {
        ToolItem(id: id, title: title, symbol: symbol, accepts: batch.types, receive: batch.receive, panel: panel)
    }

    func open(_ tool: ToolItem, files: [URL] = []) {
        if !files.isEmpty { tool.receive(files) }
        if let action = tool.action {
            if files.isEmpty { action() }
            return
        }
        openTool = tool.id
    }

    func closeTool() { openTool = nil }

    /// Drops on the Tools page go to its tiles, not to the Shelf. A web link dragged over
    /// the closed island opens this tab, for the media downloader.
    private func updateDropTab() {
        if isEnabled {
            island.pageDropTabs.insert(id)
            island.linkDropTab = id
        } else {
            island.pageDropTabs.remove(id)
            if island.linkDropTab == id { island.linkDropTab = nil }
        }
    }
}

private struct ToolsPage: View {
    let widget: ToolsWidget

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Group {
                if let tool = widget.tools.first(where: { $0.id == widget.openTool }) {
                    ToolPanelFrame(tool: tool, close: widget.closeTool) {
                        tool.panel()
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
            let links = tool.takesLinks ? ToolFiles.webLinks(urls) : []
            guard !files.isEmpty || !links.isEmpty else { return false }
            open(files.isEmpty ? links : files)
            return true
        } isTargeted: { isTargeted = $0 && (!tool.accepts.isEmpty || tool.takesLinks) }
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
                if runner.jobs.contains(where: { !$0.isActive }) {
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
        if job.isActive, let subtitle = job.subtitle {
            Text(subtitle)
                .font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                .help(subtitle)
        }
        switch job.state {
        case .waiting:
            Text("Waiting…").font(.caption2).foregroundStyle(.secondary)
        case .running:
            if let progress = job.progress {
                ProgressView(value: progress).controlSize(.mini)
            } else {
                Text("Working…").font(.caption2).foregroundStyle(.secondary)
            }
        case .done(let output):
            Text(output.detail ?? output.files.first?.lastPathComponent ?? "Done")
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
        case .waiting:
            Button { job.cancel() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Cancel")
        case .running:
            Button { job.cancel() } label: { Image(systemName: "stop.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Stop")
        case .done(let output) where !output.files.isEmpty:
            HStack(spacing: 4) {
                if output.files.count == 1, let file = output.files.first {
                    Button { runner.open(file) } label: { Image(systemName: "arrow.up.forward.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Open")
                }
                Button { runner.reveal(output.files) } label: { Image(systemName: "magnifyingglass.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Show in Finder")
            }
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

    /// The http and https links among `urls`.
    static func webLinks(_ urls: [URL]) -> [URL] {
        urls.compactMap { MediaDownloader.webLink($0.absoluteString) }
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
