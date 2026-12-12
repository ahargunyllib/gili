import Foundation
import Testing
@testable import Gili

struct MediaDownloaderTests {
    @Test func parsesProgressLines() {
        #expect(YTDLP.parse("GILI-PROGRESS 512 1024 NA") == .progress(0.5))
        #expect(YTDLP.parse("GILI-PROGRESS 300 NA 1200") == .progress(0.25))
        #expect(YTDLP.parse("GILI-PROGRESS 300 NA NA") == .progress(nil))
        #expect(YTDLP.parse("GILI-PROGRESS 2048 1024 NA") == .progress(1))
        #expect(YTDLP.parse("[youtube] abc: Downloading webpage") == nil)
    }

    @Test func parsesTheFinishedFile() {
        #expect(YTDLP.parse("GILI-FILE /tmp/x/My video [1].mp4") == .file(URL(filePath: "/tmp/x/My video [1].mp4")))
    }

    @Test func buildsArgumentsPerFormat() {
        let folder = URL(filePath: "/tmp/dl")
        let ffmpeg = URL(filePath: "/run/current-system/sw/bin/ffmpeg")
        let video = YTDLP.arguments(link: "https://youtu.be/x", format: .video, ffmpeg: ffmpeg, folder: folder)
        #expect(video.suffix(2) == ["--", "https://youtu.be/x"])
        #expect(video.contains("--merge-output-format"))
        #expect(video[video.firstIndex(of: "--ffmpeg-location")! + 1] == ffmpeg.path)
        #expect(video[video.firstIndex(of: "--paths")! + 1] == "/tmp/dl")

        let mp3 = YTDLP.arguments(link: "https://youtu.be/x", format: .mp3, ffmpeg: nil, folder: folder)
        #expect(mp3.contains("--extract-audio"))
        #expect(mp3[mp3.firstIndex(of: "--audio-format")! + 1] == "mp3")
        #expect(!mp3.contains("--ffmpeg-location"))
    }

    @Test func acceptsOnlyWebLinks() {
        #expect(MediaDownloader.webLink(" https://x.com/a/status/1\n")?.host() == "x.com")
        #expect(MediaDownloader.webLink("file:///etc/hosts") == nil)
        #expect(MediaDownloader.webLink("not a link") == nil)
        #expect(MediaDownloader.webLink("https://") == nil)
    }

    @Test func readableErrors() {
        #expect(YTDLP.readable("ERROR: Unsupported URL: https://example.com") == "Unsupported URL: https://example.com")
    }
}
