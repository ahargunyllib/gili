import Foundation

/// Synced lyrics from LRCLIB (lrclib.net), a free lyrics database with no key.
nonisolated enum Lyrics {
    struct Line: Equatable, Sendable {
        /// Seconds from the start of the track.
        var time: TimeInterval
        var text: String
    }

    enum Failure: Error, Equatable {
        /// LRCLIB has no synced lyrics for the track.
        case notFound
        case failed
    }

    private struct Response: Decodable {
        var syncedLyrics: String?
    }

    /// The request for a track. LRCLIB matches on all four fields.
    static func request(title: String, artist: String, album: String, duration: TimeInterval) -> URLRequest? {
        var components = URLComponents(string: "https://lrclib.net/api/get")
        components?.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "album_name", value: album),
            URLQueryItem(name: "duration", value: String(Int(duration.rounded()))),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        // LRCLIB asks clients to name themselves.
        request.setValue("Gili/1.0", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func fetch(title: String, artist: String, album: String, duration: TimeInterval) async throws(Failure) -> [Line] {
        guard let request = request(title: title, artist: artist, album: album, duration: duration) else { throw .failed }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw .failed
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw .notFound }
        guard status == 200 else { throw .failed }
        return try lines(from: data)
    }

    static func lines(from data: Data) throws(Failure) -> [Line] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { throw .failed }
        let lines = parse(response.syncedLyrics ?? "")
        if lines.isEmpty { throw .notFound }
        return lines
    }

    /// Reads LRC text: lines like `[01:02.34] words`. A line may carry several time tags.
    /// Lines without a time tag, like `[ar: Artist]`, are skipped.
    static func parse(_ lrc: String) -> [Line] {
        var lines: [Line] = []
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var times: [TimeInterval] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                if let time = timestamp(rest[rest.index(after: rest.startIndex)..<close]) { times.append(time) }
                rest = rest[rest.index(after: close)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            lines += times.map { Line(time: $0, text: text) }
        }
        return lines.sorted { $0.time < $1.time }
    }

    /// "01:02.34" is 62.34 seconds.
    private static func timestamp(_ tag: Substring) -> TimeInterval? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
        return minutes * 60 + seconds
    }

    /// The index of the line being sung at `position`, or nil before the first one.
    static func index(in lines: [Line], at position: TimeInterval) -> Int? {
        lines.lastIndex { $0.time <= position }
    }

    /// A line stays on screen at most this long when a long silence follows it.
    static let longestLine: TimeInterval = 8
    /// A silence at least this long between two lines counts as a break.
    static let breakLength: TimeInterval = 12

    /// The line being sung and the one after it. `current` is nil between lines: before the
    /// first line, on an empty line, and in a long break after a line has had its time.
    static func shown(in lines: [Line], at position: TimeInterval) -> (current: String?, next: String?) {
        let index = index(in: lines, at: position)
        let nextIndex = index.map { $0 + 1 } ?? 0
        let next = nextIndex < lines.count ? lines[nextIndex] : nil
        guard let index else { return (nil, next?.text) }
        let line = lines[index]
        let text = line.text.trimmingCharacters(in: .whitespaces)
        let gapAfter = (next?.time ?? .infinity) - line.time
        let isOver = gapAfter >= breakLength && position - line.time > longestLine
        return (text.isEmpty || isOver ? nil : text, next?.text)
    }
}
