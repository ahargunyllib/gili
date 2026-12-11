import Foundation

/// One parked file. The shelf keeps a bookmark to the original, never a copy.
struct ShelfItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var bookmark: Data
    /// The file name when it was added, shown if the file can no longer be found.
    var name: String

    init(url: URL) throws {
        bookmark = try url.bookmarkData()
        name = url.lastPathComponent
    }

    /// The file's current location. Bookmarks follow a file that was moved or renamed.
    func resolvedURL() -> URL? {
        var isStale = false
        return try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
    }
}

/// Saves the shelf as `items.json` in the widget's folder, so it survives a restart.
struct ShelfStore {
    let fileURL: URL

    init(directory: URL) {
        fileURL = directory.appending(path: "items.json")
    }

    func load() -> [ShelfItem] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([ShelfItem].self, from: data)) ?? []
    }

    func save(_ items: [ShelfItem]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
