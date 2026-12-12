import AppKit
import Testing
@testable import Gili

@MainActor
struct ClipboardTests {
    private func makeHistory() -> (ClipboardHistory, NSPasteboard) {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("gili-tests-\(UUID().uuidString)"))
        return (ClipboardHistory(pasteboard: pasteboard), pasteboard)
    }

    @Test func newestFirstWithoutRepeats() {
        let (history, _) = makeHistory()
        history.add("one")
        history.add("two")
        history.add("one")
        #expect(history.items.map(\.text) == ["one", "two"])
    }

    @Test func skipsBlankAndPrivateTexts() {
        let (history, _) = makeHistory()
        history.add("   \n")
        history.add("hunter2", types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"])
        #expect(history.items.isEmpty)
    }

    @Test func keepsTheLastThirty() {
        let (history, _) = makeHistory()
        for number in 1...35 { history.add("item \(number)") }
        #expect(history.items.count == ClipboardHistory.limit)
        #expect(history.items.first?.text == "item 35")
        #expect(history.items.last?.text == "item 6")
    }

    @Test func readsThePasteboardWhenItChanges() {
        let (history, pasteboard) = makeHistory()
        pasteboard.clearContents()
        pasteboard.setString("copied", forType: .string)
        history.check()
        history.check()
        #expect(history.items.map(\.text) == ["copied"])
    }

    @Test func arrowsPickAndReturnCopies() {
        let (history, pasteboard) = makeHistory()
        #expect(!history.copySelected())
        for text in ["a", "b", "c"] { history.add(text) }
        history.moveSelection(by: -1)
        #expect(history.selectedID == history.items[0].id)
        history.moveSelection(by: 1)
        history.moveSelection(by: 1)
        history.moveSelection(by: 1)
        #expect(history.selectedID == history.items[2].id)
        #expect(history.copySelected())
        #expect(pasteboard.string(forType: .string) == "a")
        #expect(history.items.first?.text == "a")
        #expect(history.selectedID == nil)
    }

    @Test func copyPutsItBackAndMovesItUp() {
        let (history, pasteboard) = makeHistory()
        history.add("old")
        history.add("new")
        history.copy(history.items[1])
        #expect(pasteboard.string(forType: .string) == "old")
        #expect(history.items.map(\.text) == ["old", "new"])
        history.check()
        #expect(history.items.count == 2)
    }
}
