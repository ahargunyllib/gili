import AppKit
import Testing
@testable import Gili

struct NotesTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        return calendar
    }

    private var day: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 9))! }

    private func tempInbox() throws -> (NotesInbox, URL) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "gili-notes-\(UUID().uuidString)")
        return (NotesInbox(folder: folder), folder)
    }

    @Test func formatsLines() {
        let link = URL(string: "https://example.com/post")!
        #expect(Note.line(text: "Try this #gili", link: link, title: "A [great] post", date: day, calendar: calendar)
                == "- [ ] Try this #gili — [A (great) post](https://example.com/post) (2026-12-12)")
        #expect(Note.line(text: "", link: link, title: nil, date: day, calendar: calendar)
                == "- [ ] https://example.com/post (2026-12-12)")
        #expect(Note.line(text: " plain\nidea ", link: nil, title: nil, date: day, calendar: calendar)
                == "- [ ] plain idea (2026-12-12)")
    }

    @Test func parsesWhatItWrites() throws {
        let link = URL(string: "https://example.com/a?b=1")!
        let line = Note.line(text: "Read later #gili", link: link, title: "Title", date: day, calendar: calendar)
        let note = try #require(Note.parse(line, index: 3))
        #expect(note == Note(lineIndex: 3, text: "Read later #gili", link: link, linkTitle: "Title", date: "2026-12-12", isDone: false))
        #expect(note.isGili)

        let bare = try #require(Note.parse("- [x] https://x.com/i/status/1 (2026-12-01)", index: 0))
        #expect(bare.isDone)
        #expect(bare.text.isEmpty)
        #expect(bare.link?.host() == "x.com")
        #expect(bare.displayText == "x.com")

        #expect(Note.parse("# Inbox", index: 0) == nil)
        #expect(Note.parse("- plain bullet", index: 0) == nil)
    }

    @Test func appendsTicksAndAddsTitles() throws {
        let (inbox, folder) = try tempInbox()
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = Note.line(text: "one", link: nil, title: nil, date: day, calendar: calendar)
        let link = URL(string: "https://example.com")!
        let second = Note.line(text: "two", link: link, title: nil, date: day, calendar: calendar)
        try inbox.append(first)
        try inbox.append(second)
        #expect(inbox.notes().map(\.text) == ["one", "two"])

        try inbox.replaceLine(second, with: Note.line(text: "two", link: link, title: "Example", date: day, calendar: calendar))
        #expect(inbox.notes().last?.linkTitle == "Example")

        let note = try #require(inbox.notes().first)
        try inbox.setDone(true, for: note)
        #expect(inbox.notes().first?.isDone == true)
        try inbox.setDone(false, for: try #require(inbox.notes().first))
        #expect(inbox.notes().first?.isDone == false)
    }

    @Test func keepsOtherLinesAndAddsMissingNewline() throws {
        let (inbox, folder) = try tempInbox()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Inbox\n\n- [ ] old (2026-12-01)".write(to: inbox.fileURL, atomically: true, encoding: .utf8)

        try inbox.append("- [ ] new (2026-12-12)")
        let text = try String(contentsOf: inbox.fileURL, encoding: .utf8)
        #expect(text == "# Inbox\n\n- [ ] old (2026-12-01)\n- [ ] new (2026-12-12)\n")
    }

    @Test func tickSkipsALineThatChanged() throws {
        let (inbox, folder) = try tempInbox()
        defer { try? FileManager.default.removeItem(at: folder) }
        try inbox.append("- [ ] one (2026-12-12)")
        let stale = Note(lineIndex: 0, text: "something else", link: nil, linkTitle: nil, date: nil, isDone: false)
        try inbox.setDone(true, for: stale)
        #expect(inbox.notes().first?.isDone == false)
    }

    @Test func readsPageTitles() {
        #expect(PageTitle.parse("<html><head><title>\n  Hello &amp; welcome </title></head>") == "Hello & welcome")
        #expect(PageTitle.parse(#"<meta property="og:title" content="OG title"><title>Plain</title>"#) == "OG title")
        #expect(PageTitle.parse(#"<meta content="Reversed" property="og:title">"#) == "Reversed")
        #expect(PageTitle.parse("<p>no title</p>") == nil)
    }

    @Test func clipboardLinks() {
        #expect(NotesService.link(from: " https://example.com/x \n")?.absoluteString == "https://example.com/x")
        #expect(NotesService.link(from: "see https://example.com") == nil)
        #expect(NotesService.link(from: "ftp://example.com") == nil)
        #expect(NotesService.link(from: "just words") == nil)
        #expect(NotesService.link(from: nil) == nil)
    }
}

@MainActor
struct NotesSharedTests {
    private func makeService(_ island: Island) throws -> (NotesService, URL) {
        let defaults = try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
        let folder = FileManager.default.temporaryDirectory.appending(path: "gili-notes-\(UUID().uuidString)")
        let storage = WidgetStorage(widgetID: "notes", defaults: defaults)
        storage.set(folder.path, for: "folder")
        return (NotesService(storage: storage, island: island), folder)
    }

    @Test func savesSharedTextOnOneLine() throws {
        let island = Island()
        let (service, folder) = try makeService(island)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(service.saveShared("An idea\n  worth   keeping #gili"))
        #expect(service.notes.last?.text == "An idea worth keeping #gili")
        #expect(island.currentPop?.title == "Saved to inbox")
    }

    @Test func sharedBlankTextIsRefused() throws {
        let (service, folder) = try makeService(Island())
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!service.saveShared("  \n "))
        #expect(service.notes.isEmpty)
    }

    @Test func providerReadsThePasteboard() throws {
        let island = Island()
        let (service, folder) = try makeService(island)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("gili-tests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.setString("Read later", forType: .string)
        var error: NSString?
        NotesServicesProvider(notes: service).saveToInbox(pasteboard, userData: nil, error: &error)
        #expect(error == nil)
        #expect(service.notes.last?.text == "Read later")
    }
}
