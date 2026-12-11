import Foundation
import Testing
@testable import Gili

struct ShelfTests {
    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "gili-shelf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeFile(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        try Data(name.utf8).write(to: url)
        return url
    }

    @Test func shelfSurvivesARestart() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try ["a.txt", "b.pdf", "c.png"].map { try makeFile($0, in: folder) }

        let first = ShelfService(directory: folder)
        first.add(files)
        let second = ShelfService(directory: folder)

        #expect(second.items.count == 3)
        #expect(second.items.compactMap { $0.resolvedURL()?.lastPathComponent } == ["a.txt", "b.pdf", "c.png"])
    }

    @Test func storesReferencesNotCopies() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try makeFile("report.txt", in: folder)

        let shelf = ShelfService(directory: folder)
        shelf.add([file])
        let moved = folder.appending(path: "renamed.txt")
        try FileManager.default.moveItem(at: file, to: moved)

        // The bookmark follows the original file to its new name.
        #expect(shelf.items.first?.resolvedURL()?.standardizedFileURL.path == moved.standardizedFileURL.path)
    }

    @Test func addingTheSameFileTwiceKeepsOne() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try makeFile("a.txt", in: folder)
        let shelf = ShelfService(directory: folder)
        shelf.add([file])
        shelf.add([file])
        #expect(shelf.items.count == 1)
    }

    @Test func removeAndClear() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try ["a.txt", "b.txt"].map { try makeFile($0, in: folder) }
        let shelf = ShelfService(directory: folder)
        shelf.add(files)
        shelf.remove(shelf.items[0])
        #expect(shelf.items.count == 1)
        shelf.clear()
        #expect(ShelfService(directory: folder).items.isEmpty)
    }
}
