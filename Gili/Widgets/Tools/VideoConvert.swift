@preconcurrency import AVFoundation
import SwiftUI

/// How to convert a video.
nonisolated enum VideoPreset: String, CaseIterable, Identifiable, Sendable {
    /// MOV → MP4 without re-encoding, when the codecs allow it.
    case mp4
    /// HEVC at up to 1080p, through AVFoundation.
    case hevc1080
    /// H.264 at a constant quality, up to 1080p wide, through ffmpeg. AVFoundation has no
    /// quality-based preset, and its fixed bitrates barely shrink screen recordings.
    case smallest

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mp4: "MP4, same quality"
        case .hevc1080: "Smaller (HEVC)"
        case .smallest: "Smallest (H.264)"
        }
    }

    var needsFFmpeg: Bool { self == .smallest }
}

/// Video convert and shrink, with `AVAssetExportSession`, or ffmpeg when AVFoundation lacks a preset.
nonisolated enum VideoConvert {
    @concurrent
    static func convert(_ input: URL, to output: URL, preset: VideoPreset, ffmpeg: URL?, progress: JobProgress) async throws {
        let asset = AVURLAsset(url: input)
        guard (try? await asset.load(.isReadable)) == true,
              let duration = try? await asset.load(.duration), duration.seconds > 0 else {
            throw JobError("\(input.lastPathComponent) isn't a video Gili can read.")
        }
        switch preset {
        case .mp4:
            let passthrough = await AVAssetExportSession.compatibility(
                ofExportPreset: AVAssetExportPresetPassthrough, with: asset, outputFileType: .mp4
            )
            try await export(asset, preset: passthrough ? AVAssetExportPresetPassthrough : AVAssetExportPresetHighestQuality, to: output, progress: progress)
        case .hevc1080:
            try await export(asset, preset: AVAssetExportPresetHEVC1920x1080, to: output, progress: progress)
        case .smallest:
            guard let ffmpeg else {
                throw JobError("This preset needs ffmpeg. Install it with \(ExternalTool.ffmpeg.installCommand).")
            }
            let total = duration.seconds
            try await ProcessRunner.run(ffmpeg, arguments: ffmpegArguments(input: input, output: output)) { line in
                if let seconds = progressSeconds(line) { progress(seconds / total) }
            }
        }
    }

    private static func export(_ asset: AVURLAsset, preset: String, to output: URL, progress: JobProgress) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw JobError("This video can't be converted with that preset.")
        }
        session.shouldOptimizeForNetworkUse = true
        let states = session.states(updateInterval: 0.25)
        let watcher = Task {
            for await state in states {
                if case .exporting(let exportProgress) = state { progress(exportProgress.fractionCompleted) }
            }
        }
        defer { watcher.cancel() }
        do {
            try await session.export(to: output, as: .mp4)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw JobError("Export failed: \(error.localizedDescription)")
        }
    }

    static func ffmpegArguments(input: URL, output: URL) -> [String] {
        [
            "-hide_banner", "-loglevel", "error", "-nostdin", "-nostats",
            "-i", input.path,
            "-vf", "scale='min(1920,iw)':-2",
            "-c:v", "libx264", "-crf", "28", "-preset", "veryfast", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-b:a", "128k",
            "-movflags", "+faststart",
            "-progress", "pipe:1",
            "-n", output.path,
        ]
    }

    /// Reads ffmpeg's `-progress` line `out_time_us=12345678` as seconds.
    static func progressSeconds(_ line: String) -> Double? {
        guard line.hasPrefix("out_time_us="), let micros = Double(line.dropFirst("out_time_us=".count)) else { return nil }
        return micros / 1_000_000
    }
}

/// The settings for Convert video.
@Observable
final class VideoConvertModel {
    let batch = FileBatch(types: [.movie], single: true)
    var preset: VideoPreset = .smallest
}

extension ToolsWidget {
    func runVideoConvert() {
        let model = videoConvert
        guard let input = model.batch.files.first else { return }
        let preset = model.preset
        let ffmpeg = preset.needsFFmpeg ? ToolLocator().locate(.ffmpeg) : nil
        let sameFormat = input.pathExtension.lowercased() == "mp4"
        let output = OutputPath.nextTo(input, extension: "mp4", suffix: preset == .mp4 && !sameFormat ? nil : "smaller")
        runner.run("Convert video", symbol: "film") { progress in
            do {
                try await VideoConvert.convert(input, to: output, preset: preset, ffmpeg: ffmpeg, progress: progress)
            } catch {
                try? FileManager.default.removeItem(at: output)
                throw error
            }
            return JobOutput([output], detail: Self.sizeChange(from: input, to: output))
        }
        model.batch.clear()
    }
}

struct VideoConvertPanel: View {
    let tools: ToolsWidget
    @Bindable var model: VideoConvertModel

    var body: some View {
        VStack(spacing: 8) {
            FileBatchList(batch: model.batch, prompt: "Drop a MOV or MP4 here, or click to choose")
            ToolActionBar(batch: model.batch, actionTitle: "Convert", run: tools.runVideoConvert) {
                Picker("Preset", selection: $model.preset) {
                    ForEach(VideoPreset.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text(hint)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hint: String {
        switch model.preset {
        case .mp4: "Changes the container only, when it can. Fast, and nothing is lost."
        case .hevc1080: "HEVC up to 1080p. Plays on Apple devices; some web apps can't."
        case .smallest: "H.264 up to 1080p wide. Plays everywhere. Slower, much smaller."
        }
    }
}
