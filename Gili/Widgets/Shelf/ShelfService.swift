import AppKit
import QuickLookThumbnailing

/// The parked files, their thumbnails, and what you can do with each one.
@Observable
final class ShelfService {
    private(set) var items: [ShelfItem] = []
    private(set) var thumbnails: [ShelfItem.ID: NSImage] = [:]

    private let store: ShelfStore

    init(directory: URL) {
        store = ShelfStore(directory: directory)
        items = store.load()
    }

    /// Parks files. A file that is already on the shelf is not added twice.
    func add(_ urls: [URL]) {
        Usage.record("shelf", "Add files")
        let known = Set(items.compactMap { $0.resolvedURL()?.standardizedFileURL })
        for url in urls where url.isFileURL && !known.contains(url.standardizedFileURL) {
            if let item = try? ShelfItem(url: url) {
                items.append(item)
            }
        }
        store.save(items)
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
        thumbnails[item.id] = nil
        store.save(items)
    }

    func clear() {
        items.removeAll()
        thumbnails.removeAll()
        store.save(items)
    }

    func open(_ item: ShelfItem) {
        Usage.record("shelf", "Open file")
        guard let url = item.resolvedURL() else { return }
        NSWorkspace.shared.open(url)
    }

    func reveal(_ item: ShelfItem) {
        Usage.record("shelf", "Show in Finder")
        guard let url = item.resolvedURL() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func airDrop(_ item: ShelfItem) {
        Usage.record("shelf", "AirDrop")
        guard let url = item.resolvedURL(), let service = NSSharingService(named: .sendViaAirDrop) else { return }
        service.perform(withItems: [url])
    }

    /// Loads a QuickLook thumbnail once, falling back to the file's icon.
    func loadThumbnail(for item: ShelfItem) async {
        guard thumbnails[item.id] == nil, let url = item.resolvedURL() else { return }
        thumbnails[item.id] = NSWorkspace.shared.icon(forFile: url.path)
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 64, height: 64),
            scale: 2,
            representationTypes: .thumbnail
        )
        if let thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
            thumbnails[item.id] = thumbnail.nsImage
        }
    }
}
