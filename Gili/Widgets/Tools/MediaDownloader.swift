import AppKit
import Synchronization
import SwiftUI

/// What to save from a link.
nonisolated enum MediaFormat: String, CaseIterable, Identifiable, Sendable {
    case video, m4a, mp3

    var id: String { rawValue }

    var label: String {
        switch self {
        case .video: "Video (MP4)"
        case .m4a: "Audio (M4A)"
        case .mp3: "Audio (MP3)"
        }
    }
}

/// The yt-dlp command line, and what its output means.
nonisolated enum YTDLP {
    enum Event: Equatable {
        /// Download progress, from 0 to 1, or nil when the size is unknown.
        case progress(Double?)
        /// The finished file.
        case file(URL)
    }

    static let progressTag = "GILI-PROGRESS"
    static let fileTag = "GILI-FILE"

    static func arguments(link: String, format: MediaFormat, ffmpeg: URL?, folder: URL) -> [String] {
        var args = [
            "--no-playlist",
            "--newline",
            "--progress",
            "--progress-template", "download:\(progressTag) %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s",
            "--print", "after_move:\(fileTag) %(filepath)s",
            "--paths", folder.path,
            "--output", "%(title).150B.%(ext)s",
        ]
        if let ffmpeg {
            args += ["--ffmpeg-location", ffmpeg.path]
        }
        switch format {
        case .video:
            args += ["--format", "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b", "--merge-output-format", "mp4"]
        case .m4a:
            args += ["--format", "ba[ext=m4a]/ba", "--extract-audio", "--audio-format", "m4a"]
        case .mp3:
            args += ["--format", "ba", "--extract-audio", "--audio-format", "mp3", "--audio-quality", "0"]
        }
        args += ["--", link]
        return args
    }

    static func parse(_ line: String) -> Event? {
        if line.hasPrefix(fileTag + " ") {
            return .file(URL(filePath: String(line.dropFirst(fileTag.count + 1))))
        }
        guard line.hasPrefix(progressTag + " ") else { return nil }
        let fields = line.split(separator: " ").dropFirst().map { Double($0) }
        guard fields.count == 3, let done = fields[0] else { return .progress(nil) }
        guard let total = fields[1] ?? fields[2], total > 0 else { return .progress(nil) }
        return .progress(min(done / total, 1))
    }

    /// yt-dlp's error line, without its "ERROR: " prefix.
    static func readable(_ message: String) -> String {
        message.hasPrefix("ERROR: ") ? String(message.dropFirst(7)) : message
    }
}

/// The media downloader: paste a link, pick video or audio, and it lands in Downloads.
@Observable
final class MediaDownloader {
    var link = ""
    var format: MediaFormat = .video
    private(set) var ytDLP: URL?
    private let locator: ToolLocator
    private let runner: JobRunner

    init(runner: JobRunner, locator: ToolLocator = ToolLocator()) {
        self.runner = runner
        self.locator = locator
    }

    var canDownload: Bool {
        ytDLP != nil && Self.webLink(link) != nil
    }

    /// Takes a link dropped on the tile or the panel.
    func receive(_ url: URL) {
        link = url.absoluteString
    }

    /// Finds yt-dlp, and fills in a link from the clipboard when the field is empty.
    func prepare() {
        ytDLP = locator.locate(.ytDLP)
        if link.isEmpty, let copied = NSPasteboard.general.string(forType: .string),
           Self.webLink(copied) != nil {
            link = copied.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func download() {
        guard let ytDLP, let url = Self.webLink(link) else { return }
        let arguments = YTDLP.arguments(
            link: url.absoluteString,
            format: format,
            ffmpeg: locator.locate(.ffmpeg),
            folder: FileManager.default.temporaryDirectory.appending(path: "gili-download-\(UUID().uuidString)")
        )
        let folder = URL(filePath: arguments[arguments.firstIndex(of: "--paths")! + 1])
        link = ""
        let shown = (url.host() ?? "") + url.path()
        runner.run("Download", symbol: format == .video ? "arrow.down.circle" : "music.note", subtitle: shown, queue: .downloads) { progress in
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = Mutex<URL?>(nil)
            do {
                try await ProcessRunner.run(ytDLP, arguments: arguments) { line in
                    switch YTDLP.parse(line) {
                    case .progress(let value): progress(value)
                    case .file(let url): file.withLock { $0 = url }
                    case nil: break
                    }
                }
            } catch let failure as ProcessFailure {
                if case .failed = failure { throw JobError(YTDLP.readable(failure.message)) }
                throw failure
            }
            guard let downloaded = file.withLock({ $0 }) else {
                throw JobError("yt-dlp finished without a file.")
            }
            let destination = OutputPath.unique(OutputPath.downloads.appending(path: downloaded.lastPathComponent))
            try FileManager.default.moveItem(at: downloaded, to: destination)
            return JobOutput([destination])
        }
    }

    /// The text as an http or https link, or nil.
    static func webLink(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(" "), let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host() != nil else { return nil }
        return url
    }
}

struct MediaDownloaderPanel: View {
    @Bindable var downloader: MediaDownloader

    var body: some View {
        if downloader.ytDLP == nil {
            WidgetUnavailableView(
                title: "yt-dlp is missing",
                message: "Install it with \(ExternalTool.ytDLP.installCommand), then open this tool again.",
                symbol: "arrow.down.circle"
            )
            .onAppear { downloader.prepare() }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "link")
                        .foregroundStyle(.secondary)
                    TextField("Paste a YouTube, X, Instagram or TikTok link", text: $downloader.link)
                        .textFieldStyle(.plain)
                        .onSubmit { if downloader.canDownload { downloader.download() } }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                HStack {
                    Picker("Format", selection: $downloader.format) {
                        ForEach(MediaFormat.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                    Button("Download") { downloader.download() }
                        .buttonStyle(.islandProminent)
                        .disabled(!downloader.canDownload)
                }
                Text("Saves to Downloads. Two run at a time, and the rest wait their turn.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in
                guard let link = ToolFiles.webLinks(urls).first else { return false }
                downloader.receive(link)
                return true
            }
            .onAppear { downloader.prepare() }
        }
    }
}
