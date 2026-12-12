import Foundation
import Synchronization
import Testing
@testable import Gili

struct VideoConvertTests {
    @Test func readsFFmpegProgress() {
        #expect(VideoConvert.progressSeconds("out_time_us=2500000") == 2.5)
        #expect(VideoConvert.progressSeconds("out_time_us=N/A") == nil)
        #expect(VideoConvert.progressSeconds("frame=12") == nil)
    }

    @Test func ffmpegArgumentsCapTheWidthAndNeverOverwrite() {
        let args = VideoConvert.ffmpegArguments(input: URL(filePath: "/x/in.mov"), output: URL(filePath: "/x/out.mp4"))
        #expect(args[args.firstIndex(of: "-vf")! + 1] == "scale='min(1920,iw)':-2")
        #expect(args.suffix(2) == ["-n", "/x/out.mp4"])
        #expect(args.contains("pipe:1"))
    }

    @Test func notAVideo() async throws {
        let input = FileManager.default.temporaryDirectory.appending(path: "gili-\(UUID().uuidString).mov")
        try Data("nope".utf8).write(to: input)
        await #expect(throws: JobError("\(input.lastPathComponent) isn't a video Gili can read.")) {
            try await VideoConvert.convert(input, to: input.appendingPathExtension("mp4"), preset: .mp4, ffmpeg: nil, progress: JobProgress { _ in })
        }
    }

    @Test(.enabled(if: ToolLocator().locate(.ffmpeg) != nil, "needs ffmpeg"))
    func movBecomesASmallerMP4() async throws {
        let ffmpeg = try #require(ToolLocator().locate(.ffmpeg))
        let folder = FileManager.default.temporaryDirectory.appending(path: "gili-video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let input = folder.appending(path: "clip.mov")
        try await ProcessRunner.run(ffmpeg, arguments: [
            "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=30:duration=2",
            "-c:v", "h264_videotoolbox", "-b:v", "20M", input.path,
        ])
        for preset in VideoPreset.allCases {
            let output = folder.appending(path: "\(preset.rawValue).mp4")
            let updates = Mutex(0)
            try await VideoConvert.convert(input, to: output, preset: preset, ffmpeg: ffmpeg, progress: JobProgress { _ in updates.withLock { $0 += 1 } })
            let before = try #require(FileSize.bytes(of: input)), after = try #require(FileSize.bytes(of: output))
            #expect(after > 0)
            if preset != .mp4 { #expect(after < before, "\(preset)") }
        }
    }
}
