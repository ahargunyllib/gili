import AppKit

/// What Spotify is playing. Updates when Spotify posts a playback change,
/// and when Spotify launches or quits.
@Observable
final class NowPlayingService {
    enum Status: Equatable {
        /// Spotify isn't running, or nothing is loaded.
        case idle
        case ready
        case unavailable(String)
    }

    private(set) var status: Status = .idle
    private(set) var track: SpotifyClient.Snapshot?
    private(set) var artwork: NSImage?
    /// When `track.position` was read, to move the progress bar forward between updates.
    private(set) var positionDate = Date.now
    /// Synced lyrics for the track, when LRCLIB has them.
    private(set) var lyrics: [Lyrics.Line]?

    private let client = SpotifyClient()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var artworkURL: URL?
    private var refreshTask: Task<Void, Never>?
    /// The track the lyrics belong to, so they're fetched once per track.
    private var lyricsKey: String?

    var isPlaying: Bool { status == .ready && track?.isPlaying == true }

    /// The playback position now, estimated from the last read.
    func position(at date: Date) -> TimeInterval {
        guard let track else { return 0 }
        let elapsed = track.isPlaying ? date.timeIntervalSince(positionDate) : 0
        return min(track.duration, track.position + elapsed)
    }

    // MARK: Lifecycle

    func start() {
        guard observers.isEmpty else { return }
        let distributed = DistributedNotificationCenter.default()
        observers.append((distributed, distributed.addObserver(
            forName: SpotifyClient.playbackChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }))
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append((workspace, workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == SpotifyClient.bundleID else { return }
                MainActor.assumeIsolated { self?.refresh() }
            }))
        }
        refresh()
    }

    func stop() {
        for (center, observer) in observers {
            center.removeObserver(observer)
        }
        observers.removeAll()
        refreshTask?.cancel()
        status = .idle
        track = nil
    }

    // MARK: Controls

    func playPause() {
        Usage.record("nowplaying", "Play/pause")
        control { try await $0.playPause() }
    }

    func next() {
        Usage.record("nowplaying", "Next track")
        control { try await $0.next() }
    }

    func previous() {
        Usage.record("nowplaying", "Previous track")
        control { try await $0.previous() }
    }

    func seek(to seconds: TimeInterval) {
        Usage.record("nowplaying", "Seek")
        if var track {
            track.position = seconds
            self.track = track
            positionDate = .now
        }
        control { try await $0.seek(to: seconds) }
    }

    private func control(_ action: @escaping @Sendable (SpotifyClient) async throws -> Void) {
        let client = client
        Task {
            do {
                try await action(client)
            } catch {
                apply(error as? SpotifyClient.Failure ?? .failed(error.localizedDescription))
            }
            refresh()
        }
    }

    // MARK: Reading

    func refresh() {
        refreshTask?.cancel()
        let client = client
        refreshTask = Task {
            do {
                let snapshot = try await client.snapshot()
                guard !Task.isCancelled else { return }
                apply(snapshot)
            } catch {
                apply(error as? SpotifyClient.Failure ?? .failed(error.localizedDescription))
            }
        }
    }

    private func apply(_ snapshot: SpotifyClient.Snapshot?) {
        positionDate = .now
        track = snapshot
        status = snapshot == nil ? .idle : .ready
        if snapshot?.artworkURL != artworkURL {
            artworkURL = snapshot?.artworkURL
            artwork = nil
            loadArtwork()
        }
        let key = snapshot.map { "\($0.artist)\n\($0.title)" }
        if key != lyricsKey {
            lyricsKey = key
            lyrics = nil
            loadLyrics()
        }
    }

    /// The lyric line being sung now, and the next one.
    func lyricLines(at date: Date) -> (current: String?, next: String?)? {
        guard let lyrics else { return nil }
        let index = Lyrics.index(in: lyrics, at: position(at: date))
        let next = (index.map { $0 + 1 } ?? 0)
        return (index.map { lyrics[$0].text }, next < lyrics.count ? lyrics[next].text : nil)
    }

    private func loadLyrics() {
        guard let track, let key = lyricsKey else { return }
        Task {
            // Music can play on while the Mac is locked. The lyrics wait until I'm back.
            await Presence.shared.whenHere()
            guard key == lyricsKey else { return }
            let lines = try? await Lyrics.fetch(title: track.title, artist: track.artist, album: track.album, duration: track.duration)
            guard key == lyricsKey else { return }
            lyrics = lines
        }
    }

    private func apply(_ failure: SpotifyClient.Failure) {
        track = nil
        switch failure {
        case .notAllowed:
            status = .unavailable("Allow Gili to control Spotify in System Settings › Privacy & Security › Automation.")
        case .failed:
            status = .unavailable("Spotify didn't answer.")
        }
    }

    private func loadArtwork() {
        guard let url = artworkURL else { return }
        Task {
            await Presence.shared.whenHere()
            guard url == artworkURL else { return }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  url == artworkURL else { return }
            artwork = NSImage(data: data)
        }
    }
}

extension NowPlayingService {
    /// A made-up track for render mode.
    func loadSample() {
        status = .ready
        track = SpotifyClient.Snapshot(
            isPlaying: true,
            title: "Harbour Lights",
            artist: "The Low Tides",
            album: "Slow Water",
            duration: 214,
            position: 71
        )
        positionDate = .now
        lyrics = [
            Lyrics.Line(time: 60, text: "We left the lamps on by the pier"),
            Lyrics.Line(time: 68, text: "So the boats could find their way back here"),
            Lyrics.Line(time: 76, text: "And the tide kept time for us all night"),
        ]
    }
}
