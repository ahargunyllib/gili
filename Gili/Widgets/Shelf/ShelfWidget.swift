import SwiftUI
import UniformTypeIdentifiers

/// Park files on the island and drag them out later.
@Observable
final class ShelfWidget: GiliWidget {
    nonisolated let id = "shelf"
    let title = "Shelf"
    let symbol = "tray.full"

    let service: ShelfService
    private let storage: WidgetStorage
    private let island: Island

    var isEnabled: Bool {
        didSet {
            storage.set(isEnabled, for: "enabled")
            updateDropTarget()
        }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        island = context.island
        isEnabled = storage.bool("enabled", default: true)
        service = ShelfService(directory: storage.directory)
        updateDropTarget()
    }

    func start() async { updateDropTarget() }
    func stop() {}

    func page() -> some View { ShelfPage(service: service) }

    /// Files dragged onto the island, even while it is closed, land on the shelf.
    private func updateDropTarget() {
        if isEnabled {
            island.fileDropTarget = Island.FileDropTarget(tab: id) { [weak self] urls in
                self?.service.add(urls)
            }
        } else if island.fileDropTarget?.tab == id {
            island.fileDropTarget = nil
        }
    }
}

private struct ShelfPage: View {
    let service: ShelfService

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .undoBar(service.undo)
    }

    @ViewBuilder private var content: some View {
        if service.items.isEmpty {
            WidgetUnavailableView(
                title: "Shelf is empty",
                message: "Drop files on the island to park them here.",
                symbol: "tray"
            )
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(service.items.count) \(service.items.count == 1 ? "file" : "files")")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear all") { service.clear() }
                        .controlSize(.small)
                }
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(service.items) { item in
                            ShelfTile(item: item, service: service)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.never)
                Text("Drag a file out to use it. Right-click for more.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

private struct ShelfTile: View {
    let item: ShelfItem
    let service: ShelfService

    var body: some View {
        let url = item.resolvedURL()
        VStack(spacing: 6) {
            Group {
                if let image = service.thumbnails[item.id] {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "doc")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: 64)
            Text(url?.lastPathComponent ?? item.name)
                .font(.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 88)
                .foregroundStyle(url == nil ? .secondary : .primary)
        }
        .padding(6)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .opacity(url == nil ? 0.5 : 1)
        .onDrag {
            guard let url else { return NSItemProvider() }
            return NSItemProvider(object: url as NSURL)
        }
        .onTapGesture(count: 2) { service.open(item) }
        .contextMenu {
            Button("Open") { service.open(item) }
            Button("Reveal in Finder") { service.reveal(item) }
            Button("AirDrop") { service.airDrop(item) }
            Divider()
            Button("Remove") { service.remove(item) }
        }
        .help(url?.path ?? "\(item.name) can't be found")
        .task(id: item.id) { await service.loadThumbnail(for: item) }
    }
}
