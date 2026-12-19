import AppKit
import Testing
@testable import Gili

@MainActor
struct UndoTests {
    @Test func undoRunsOnceAndCloses() {
        let offer = UndoOffer()
        var undone = 0
        offer.offer("Removed “a”") { undone += 1 }
        #expect(offer.current?.title == "Removed “a”")
        offer.undo()
        offer.undo()
        #expect(undone == 1)
        #expect(offer.current == nil)
    }

    @Test func aNewRemovalReplacesTheOffer() {
        let offer = UndoOffer()
        var undone: [String] = []
        offer.offer("a") { undone.append("a") }
        offer.offer("b") { undone.append("b") }
        offer.undo()
        #expect(undone == ["b"])
    }

    @Test func theOfferEndsAfterItsWindow() async throws {
        let offer = UndoOffer(window: .milliseconds(50))
        offer.offer("a") {}
        try await Task.sleep(for: .milliseconds(300))
        #expect(offer.current == nil)
    }

    @Test func shelfFileComesBackInItsPlace() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gili-undo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try ["a.txt", "b.txt", "c.txt"].map { name in
            let url = folder.appending(path: name)
            try Data(name.utf8).write(to: url)
            return url
        }
        let shelf = ShelfService(directory: folder)
        shelf.add(files)

        shelf.remove(shelf.items[1])
        #expect(shelf.items.map(\.name) == ["a.txt", "c.txt"])
        shelf.undo.undo()
        #expect(shelf.items.map(\.name) == ["a.txt", "b.txt", "c.txt"])
        #expect(ShelfService(directory: folder).items.count == 3)

        shelf.clear()
        #expect(shelf.items.isEmpty)
        shelf.undo.undo()
        #expect(shelf.items.map(\.name) == ["a.txt", "b.txt", "c.txt"])
    }

    @Test func clipboardTextComesBackInItsPlace() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("gili-tests-\(UUID().uuidString)"))
        let history = ClipboardHistory(pasteboard: pasteboard)
        history.add("one")
        history.add("two")
        history.add("three")

        history.remove(history.items[1])
        #expect(history.items.map(\.text) == ["three", "one"])
        history.undo.undo()
        #expect(history.items.map(\.text) == ["three", "two", "one"])

        history.clearWithUndo()
        history.undo.undo()
        #expect(history.items.map(\.text) == ["three", "two", "one"])
    }

    @Test func turningClipboardOffForgetsTheUndo() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("gili-tests-\(UUID().uuidString)"))
        let history = ClipboardHistory(pasteboard: pasteboard)
        history.add("secret")
        history.remove(history.items[0])
        history.clear()
        history.undo.undo()
        #expect(history.items.isEmpty)
    }

    @Test func noteLineComesBackInItsPlace() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gili-notes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = NotesInbox(folder: folder)
        for text in ["- [ ] one", "- [ ] two", "- [ ] three"] { try inbox.append(text) }
        let before = try String(contentsOf: inbox.fileURL, encoding: .utf8)
        let two = try #require(inbox.notes().first { $0.text == "two" })

        let line = try #require(try inbox.removeLine(of: two))
        #expect(inbox.notes().map(\.text) == ["one", "three"])
        try inbox.insertLine(line, at: two.lineIndex)
        #expect(try String(contentsOf: inbox.fileURL, encoding: .utf8) == before)
    }

    @Test func aNoteEditedElsewhereIsLeftAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gili-notes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = NotesInbox(folder: folder)
        try inbox.append("- [ ] one")
        var stale = try #require(inbox.notes().first)
        stale.text = "changed"
        #expect(try inbox.removeLine(of: stale) == nil)
        #expect(inbox.notes().count == 1)
    }
}
