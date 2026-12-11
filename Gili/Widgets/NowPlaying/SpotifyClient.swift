import Foundation

/// Talks to Spotify through AppleScript, run with `/usr/bin/osascript` off the main thread,
/// so the first Automation permission prompt never blocks the island.
struct SpotifyClient: Sendable {
    static let bundleID = "com.spotify.client"
    /// Spotify posts this distributed notification when the track or the play state changes.
    static let playbackChanged = Notification.Name("com.spotify.client.PlaybackStateChanged")

    struct Snapshot: Equatable, Sendable {
        var isPlaying: Bool
        var title: String
        var artist: String
        var album: String
        var duration: TimeInterval
        var position: TimeInterval
        var artworkURL: URL?
    }

    enum Failure: Error, Equatable {
        /// The user hasn't allowed Gili to control Spotify (AppleScript error -1743).
        case notAllowed
        case failed(String)
    }

    /// The current track, or nil when Spotify is stopped or not running.
    /// Never launches Spotify.
    func snapshot() async throws(Failure) -> Snapshot? {
        let separator = "\u{1F}"
        let script = """
        if application "Spotify" is running then
            tell application "Spotify"
                set s to player state as string
                if s is "stopped" then return "stopped"
                set t to current track
                set d to character id 31
                return s & d & (name of t) & d & (artist of t) & d & (album of t) & d & (duration of t) & d & (player position) & d & (artwork url of t)
            end tell
        end if
        return "notrunning"
        """
        let output = try await run(script)
        return Self.parse(output, separator: separator)
    }

    func playPause() async throws(Failure) { _ = try await tell("playpause") }
    func next() async throws(Failure) { _ = try await tell("next track") }
    func previous() async throws(Failure) { _ = try await tell("previous track") }

    func seek(to seconds: TimeInterval) async throws(Failure) {
        _ = try await tell("set player position to \(Int(seconds.rounded()))")
    }

    /// Parses the script's output. `duration` arrives in milliseconds, `player position` in
    /// seconds, with the locale's decimal separator.
    static func parse(_ output: String, separator: String) -> Snapshot? {
        let fields = output.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: separator)
        guard fields.count >= 7 else { return nil }
        let number = { (text: String) in Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        return Snapshot(
            isPlaying: fields[0] == "playing",
            title: fields[1],
            artist: fields[2],
            album: fields[3],
            duration: number(fields[4]) / 1000,
            position: number(fields[5]),
            artworkURL: URL(string: fields[6])
        )
    }

    private func tell(_ command: String) async throws(Failure) -> String {
        try await run("""
        if application "Spotify" is running then
            tell application "Spotify" to \(command)
        end if
        """)
    }

    private func run(_ script: String) async throws(Failure) -> String {
        let result: Result<String, Failure> = await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script]
            let output = Pipe()
            let errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            do {
                try process.run()
            } catch {
                return .failure(.failed(error.localizedDescription))
            }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let errorData = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let message = String(decoding: errorData, as: UTF8.self)
                return .failure(message.contains("-1743") ? .notAllowed : .failed(message))
            }
            return .success(String(decoding: data, as: UTF8.self))
        }.value
        return try result.get()
    }
}
