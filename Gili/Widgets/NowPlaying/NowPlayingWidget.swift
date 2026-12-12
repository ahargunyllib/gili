import SwiftUI

/// What Spotify is playing: album art and audio bars in peek, controls on the page.
@Observable
final class NowPlayingWidget: GiliWidget {
    nonisolated let id = "nowplaying"
    let title = "Music"
    let symbol = "music.note"

    let service = NowPlayingService()
    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
    }

    func start() async { service.start() }
    func stop() { service.stop() }

    var peekPriority: Int { PeekPriority.nowPlaying }

    var peek: PeekContent? {
        guard service.isPlaying else { return nil }
        let service = service
        return PeekContent {
            Artwork(image: service.artwork, size: 22, cornerRadius: 5)
        } trailing: {
            AudioBars()
        }
    }

    func page() -> some View { NowPlayingPage(service: service) }
}

private struct NowPlayingPage: View {
    let service: NowPlayingService

    var body: some View {
        switch service.status {
        case .unavailable(let message):
            WidgetUnavailableView(message: message, symbol: "music.note")
        case .idle:
            WidgetUnavailableView(title: "Nothing playing", message: "Play something in Spotify.", symbol: "music.note")
        case .ready:
            if let track = service.track {
                HStack(spacing: 20) {
                    Artwork(image: service.artwork, size: 150, cornerRadius: 12)
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.title3.weight(.semibold))
                            Text(track.artist)
                                .foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        ProgressBar(service: service, duration: track.duration)
                        Controls(service: service, isPlaying: track.isPlaying)
                        if service.lyrics != nil {
                            LyricsView(service: service)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// A scrubbable progress bar. While dragging, it shows the drag position; on release, it seeks.
/// The lyric line being sung, with the next one dimmed below it.
private struct LyricsView: View {
    let service: NowPlayingService

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let lines = service.lyricLines(at: context.date)
            VStack(alignment: .leading, spacing: 2) {
                Text(lines?.current ?? "…")
                    .font(.callout.weight(.semibold))
                Text(lines?.next ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .animation(.smooth(duration: 0.3), value: lines?.current)
        }
    }
}

private struct ProgressBar: View {
    let service: NowPlayingService
    let duration: TimeInterval
    @State private var dragValue: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let position = dragValue ?? service.position(at: context.date)
            VStack(spacing: 2) {
                Slider(
                    value: Binding(get: { position }, set: { dragValue = $0 }),
                    in: 0...max(duration, 1)
                ) { editing in
                    if !editing, let value = dragValue {
                        service.seek(to: value)
                        dragValue = nil
                    }
                }
                .controlSize(.small)
                .tint(.white)
                HStack {
                    Text(Self.format(position))
                    Spacer()
                    Text("-" + Self.format(max(0, duration - position)))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct Controls: View {
    let service: NowPlayingService
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 28) {
            Button { service.previous() } label: { Image(systemName: "backward.fill") }
            Button { service.playPause() } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.title)
                    .frame(width: 32)
            }
            Button { service.next() } label: { Image(systemName: "forward.fill") }
        }
        .font(.title3)
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.1))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

/// Four bars that bounce while music plays.
private struct AudioBars: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<4, id: \.self) { index in
                    let phase = time * (5 + Double(index) * 1.7) + Double(index)
                    Capsule()
                        .fill(.white)
                        .frame(width: 3, height: 5 + 9 * abs(sin(phase)))
                }
            }
            .animation(.easeInOut(duration: 0.12), value: Int(time * 8))
        }
        .frame(height: 16)
    }
}
