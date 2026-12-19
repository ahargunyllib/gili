import Foundation

/// One note: one Markdown task line in `inbox.md`.
///
/// The line is `- [ ] text — [Page title](https://link) (2026-12-12)`. The link part is a bare
/// URL when there is no title, and is left out when there is no link.
struct Note: Equatable, Identifiable {
    /// The line's index in the file, so ticking it changes the right line.
    var lineIndex: Int
    var text: String
    var link: URL?
    var linkTitle: String?
    var date: String?
    var isDone: Bool

    var id: Int { lineIndex }

    /// Ideas for Gili itself.
    var isGili: Bool { text.localizedCaseInsensitiveContains("#gili") }

    /// The words to show: the text, or the page title when the note is only a link.
    var displayText: String {
        if !text.isEmpty { return text }
        return linkTitle ?? link?.host() ?? ""
    }

    /// Formats a new, open note.
    static func line(text: String, link: URL?, title: String?, date: Date, calendar: Calendar = .current) -> String {
        var parts: [String] = []
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        if !text.isEmpty { parts.append(text) }
        if let link {
            if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                parts.append("[\(escape(title))](\(link.absoluteString))")
            } else {
                parts.append(link.absoluteString)
            }
        }
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        let stamp = String(format: "%04d-%02d-%02d", day.year!, day.month!, day.day!)
        return "- [ ] \(parts.joined(separator: " — ")) (\(stamp))"
    }

    /// Square brackets would end the Markdown link text early.
    private static func escape(_ title: String) -> String {
        title.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
    }

    /// Reads a task line. Lines that aren't `- [ ]` or `- [x]` tasks return nil.
    static func parse(_ line: String, index: Int) -> Note? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let isDone: Bool
        if trimmed.hasPrefix("- [ ] ") {
            isDone = false
        } else if trimmed.lowercased().hasPrefix("- [x] ") {
            isDone = true
        } else {
            return nil
        }
        var body = String(trimmed.dropFirst(6))

        var date: String?
        if let match = body.firstMatch(of: /\s*\((\d{4}-\d{2}-\d{2})\)$/) {
            date = String(match.1)
            body.removeSubrange(match.range)
        }

        var link: URL?
        var linkTitle: String?
        if let match = body.firstMatch(of: /\[([^\]]*)\]\((https?:\/\/[^\s)]+)\)/) {
            linkTitle = String(match.1)
            link = URL(string: String(match.2))
            body.removeSubrange(match.range)
        } else if let match = body.firstMatch(of: /https?:\/\/\S+/) {
            link = URL(string: String(match.0))
            body.removeSubrange(match.range)
        }

        let text = body
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "—").union(.whitespaces))
        return Note(lineIndex: index, text: text, link: link, linkTitle: linkTitle, date: date, isDone: isDone)
    }
}

/// The plain Markdown file notes go into, one line per note. Other editors can change it too,
/// so every operation reads the file fresh.
struct NotesInbox {
    let fileURL: URL

    init(folder: URL) {
        fileURL = folder.appending(path: "inbox.md")
    }

    private func lines() -> [String] {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n")
    }

    /// Every note in the file, oldest first.
    func notes() -> [Note] {
        lines().enumerated().compactMap { Note.parse($1, index: $0) }
    }

    /// Adds a line at the end, creating the folder and file when needed.
    func append(_ line: String) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var text = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
        if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
        text += line + "\n"
        try text.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// Swaps the last line equal to `old` for `new`. Does nothing if no line matches,
    /// for example when the note was edited elsewhere in the meantime.
    func replaceLine(_ old: String, with new: String) throws {
        var all = lines()
        guard let index = all.lastIndex(of: old) else { return }
        all[index] = new
        try all.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// Takes a note's line out of the file and returns it. Returns nil and changes nothing if
    /// the line changed since it was read.
    func removeLine(of note: Note) throws -> String? {
        var all = lines()
        guard all.indices.contains(note.lineIndex),
              let current = Note.parse(all[note.lineIndex], index: note.lineIndex),
              current.text == note.text, current.link == note.link else { return nil }
        let line = all.remove(at: note.lineIndex)
        try all.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        return line
    }

    /// Puts a line back at `index`, or at the end when the file got shorter.
    func insertLine(_ line: String, at index: Int) throws {
        var all = lines()
        all.insert(line, at: min(index, all.count))
        try all.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// Ticks or unticks a note. Does nothing if the line changed since it was read.
    func setDone(_ done: Bool, for note: Note) throws {
        var all = lines()
        guard all.indices.contains(note.lineIndex),
              let current = Note.parse(all[note.lineIndex], index: note.lineIndex),
              current.text == note.text, current.link == note.link else { return }
        let line = all[note.lineIndex]
        guard let box = line.range(of: done ? "[ ]" : "[x]", options: .caseInsensitive) else { return }
        all[note.lineIndex] = line.replacingCharacters(in: box, with: done ? "[x]" : "[ ]")
        try all.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
    }
}

/// Finds a web page's title, for links saved with a note.
nonisolated enum PageTitle {
    /// Fetches the page and reads its title. Nil on any failure, after at most `timeout` seconds.
    static func fetch(_ url: URL, timeout: TimeInterval = 5) async -> String? {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        // A browser User-Agent, because some sites send an empty page to unknown clients.
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode ?? 0 < 400 else { return nil }
        let html = String(decoding: data.prefix(512 * 1024), as: UTF8.self)
        return parse(html)
    }

    /// Prefers `og:title`, then `<title>`.
    static func parse(_ html: String) -> String? {
        let og = html.firstMatch(of: /<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']*)["']/.ignoresCase())?.1
            ?? html.firstMatch(of: /<meta[^>]+content=["']([^"']*)["'][^>]+property=["']og:title["']/.ignoresCase())?.1
        let title = og ?? html.firstMatch(of: /<title[^>]*>([^<]*)<\/title>/.ignoresCase())?.1
        guard let title else { return nil }
        let clean = decodeEntities(String(title))
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return clean.isEmpty ? nil : clean
    }

    static func decodeEntities(_ text: String) -> String {
        var result = text
        for (entity, character) in [("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        return result
    }
}
