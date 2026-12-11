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

    private let client = SpotifyClient()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var artworkURL: URL?
    private var refreshTask: Task<Void, Never>?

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

    func playPause() { control { try await $0.playPause() } }
    func next() { control { try await $0.next() } }
    func previous() { control { try await $0.previous() } }

    func seek(to seconds: TimeInterval) {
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
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  url == artworkURL else { return }
            artwork = NSImage(data: data)
        }
    }
}
