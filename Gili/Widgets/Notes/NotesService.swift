import AppKit

/// Quick capture into a Markdown inbox. A note is saved the moment Enter is pressed;
/// a link's page title is fetched afterwards and added to the same line.
@Observable
final class NotesService {
    /// The folder that holds `inbox.md`.
    var folderPath: String {
        didSet {
            storage.set(folderPath, for: "folder")
            reload()
        }
    }

    var draft = ""
    /// The link that goes with the draft, taken from the clipboard when capture starts.
    var draftLink: URL?
    var showsOnlyGili = false

    /// Bumped to move keyboard focus to the capture field.
    private(set) var focusRequest = 0
    private(set) var notes: [Note] = []
    /// Undo for the last note taken out.
    let undo = UndoOffer()
    private(set) var errorMessage: String?

    private let storage: WidgetStorage
    private let island: Island
    /// True when the hotkey opened the island; then Enter also closes it.
    private var capturingFromHotKey = false
    /// The clipboard's change count at the last pre-fill, so one copied link is offered once.
    private var lastPasteboardChange = -1
    /// True in render mode: the made-up notes stay, and the folder and clipboard aren't read.
    private var showsSample = false

    static let defaultFolder = URL.documentsDirectory.appending(path: "Gili", directoryHint: .isDirectory).path

    init(storage: WidgetStorage, island: Island) {
        self.storage = storage
        self.island = island
        folderPath = storage.string("folder") ?? Self.defaultFolder
    }

    var inbox: NotesInbox {
        NotesInbox(folder: URL(filePath: (folderPath as NSString).expandingTildeInPath, directoryHint: .isDirectory))
    }

    /// The last 20 notes, newest first, filtered to `#gili` when asked.
    var recent: [Note] {
        let shown = showsOnlyGili ? notes.filter(\.isGili) : notes
        return Array(shown.suffix(20).reversed())
    }

    func reload() {
        guard !showsSample else { return }
        notes = inbox.notes()
    }

    // MARK: Capture

    /// Opens the island on the Notes tab with the cursor in the capture field.
    func captureFromHotKey(tab: String) {
        Usage.record("notes", "Hotkey")
        capturingFromHotKey = true
        beginCapture()
        island.open(tab: tab, keyboard: true)
    }

    /// Pre-fills the link from the clipboard, once per copy, and asks for focus.
    func beginCapture() {
        guard !showsSample else { return }
        let pasteboard = NSPasteboard.general
        if draft.isEmpty && draftLink == nil && pasteboard.changeCount != lastPasteboardChange {
            lastPasteboardChange = pasteboard.changeCount
            draftLink = Self.link(from: pasteboard.string(forType: .string))
        }
        focusRequest += 1
    }

    /// Saves the draft as a new line now, then adds the page title when it arrives.
    func save() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard add(text: text, link: draftLink) else { return }
        Usage.record("notes", "Save note")
        draft = ""
        draftLink = nil
        if capturingFromHotKey {
            capturingFromHotKey = false
            island.close()
        }
    }

    /// Saves text sent from another app, through the Services menu. A lone link is saved
    /// as a link; other text is saved on one line.
    @discardableResult
    func saveShared(_ shared: String) -> Bool {
        Usage.record("notes", "Save from Services menu")
        let link = Self.link(from: shared)
        let text = link == nil ? Self.oneLine(shared) : ""
        guard add(text: text, link: link) else { return false }
        island.pop(Pop(source: "notes", symbol: "tray.and.arrow.down", title: "Saved to inbox", detail: link?.host() ?? text))
        return true
    }

    /// Appends a note, then fills in the link's page title when it arrives.
    /// Returns false when there is nothing to save or the file can't be written.
    private func add(text: String, link: URL?) -> Bool {
        guard !text.isEmpty || link != nil else { return false }
        let now = Date.now
        let line = Note.line(text: text, link: link, title: nil, date: now)
        do {
            try inbox.append(line)
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't write to \(inbox.fileURL.path): \(error.localizedDescription)"
            return false
        }
        reload()
        if let link {
            Task {
                guard let title = await PageTitle.fetch(link) else { return }
                try? inbox.replaceLine(line, with: Note.line(text: text, link: link, title: title, date: now))
                reload()
            }
        }
        return true
    }

    /// Joins lines and runs of spaces, so a note stays one Markdown line.
    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Leaves capture without saving, when the page goes away. The draft stays for next time,
    /// and a later save from the page leaves the island open.
    func endCapture() {
        capturingFromHotKey = false
    }

    /// Takes a note out of the inbox, with Undo.
    func remove(_ note: Note) {
        Usage.record("notes", "Remove a note")
        let inbox = inbox
        guard let line = try? inbox.removeLine(of: note) else { return }
        reload()
        undo.offer("Removed “\(note.displayText)”") { [weak self] in
            try? inbox.insertLine(line, at: note.lineIndex)
            self?.reload()
        }
    }

    func setDone(_ done: Bool, for note: Note) {
        Usage.record("notes", "Tick a note")
        try? inbox.setDone(done, for: note)
        reload()
    }

    /// An http or https URL, when the text is exactly one.
    static func link(from text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.contains(where: \.isWhitespace),
              let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host() != nil else { return nil }
        return url
    }
}

extension NotesService {
    /// Made-up notes for render mode.
    func loadSample() {
        showsSample = true
        notes = [
            Note(lineIndex: 0, text: "Book the dentist for next week", date: "2026-12-19", isDone: false),
            Note(lineIndex: 1, text: "Island idea: show the tide times #gili", date: "2026-12-18", isDone: false),
            Note(lineIndex: 2, text: "Read later", link: URL(string: "https://example.com/slow-software"), linkTitle: "In praise of slow software", date: "2026-12-17", isDone: false),
            Note(lineIndex: 3, text: "Return the library books", date: "2026-12-16", isDone: true),
        ]
    }
}
