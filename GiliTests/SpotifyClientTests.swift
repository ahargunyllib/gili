import Foundation
import Testing
@testable import Gili

struct SpotifyClientTests {
    private let separator = "\u{1F}"

    @Test func parsesAPlayingTrackWithACommaDecimal() throws {
        let output = ["playing", "Harap Dan Tuah", "Hursa", "Album", "250000", "99,930999755859", "https://i.scdn.co/image/abc"]
            .joined(separator: separator) + "\n"
        let track = try #require(SpotifyClient.parse(output, separator: separator))
        #expect(track.isPlaying)
        #expect(track.title == "Harap Dan Tuah")
        #expect(track.duration == 250)
        #expect(abs(track.position - 99.93) < 0.01)
        #expect(track.artworkURL?.host() == "i.scdn.co")
    }

    @Test func pausedAndDotDecimal() throws {
        let output = ["paused", "A", "B", "C", "1000", "0.5", ""].joined(separator: separator)
        let track = try #require(SpotifyClient.parse(output, separator: separator))
        #expect(!track.isPlaying)
        #expect(track.position == 0.5)
        #expect(track.artworkURL == nil)
    }

    @Test func stoppedOrNotRunningIsNil() {
        #expect(SpotifyClient.parse("stopped", separator: separator) == nil)
        #expect(SpotifyClient.parse("notrunning\n", separator: separator) == nil)
    }
}

struct LyricsTests {
    @Test func parsesLRC() {
        let lrc = """
        [ar: Someone]
        [00:12.50] First line
        [00:15.00][01:15.00] Chorus
        [00:20.10]
        """
        let lines = Lyrics.parse(lrc)
        #expect(lines.map(\.time) == [12.5, 15, 20.1, 75])
        #expect(lines.map(\.text) == ["First line", "Chorus", "", "Chorus"])
    }

    @Test func findsTheLineAtAPosition() {
        let lines = Lyrics.parse("[00:10.00] a\n[00:20.00] b")
        #expect(Lyrics.index(in: lines, at: 5) == nil)
        #expect(Lyrics.index(in: lines, at: 10) == 0)
        #expect(Lyrics.index(in: lines, at: 25) == 1)
    }

    @Test func readsTheResponse() throws {
        let data = Data(#"{"id":1,"syncedLyrics":"[00:01.00] hi","plainLyrics":"hi"}"#.utf8)
        #expect(try Lyrics.lines(from: data) == [Lyrics.Line(time: 1, text: "hi")])
        #expect(throws: Lyrics.Failure.notFound) { try Lyrics.lines(from: Data(#"{"syncedLyrics":null}"#.utf8)) }
    }

    @Test func requestNamesTheTrack() throws {
        let request = try #require(Lyrics.request(title: "Hey Jude", artist: "The Beatles", album: "1", duration: 431.2))
        let url = try #require(request.url?.absoluteString)
        #expect(url.hasPrefix("https://lrclib.net/api/get?"))
        #expect(url.contains("track_name=Hey%20Jude"))
        #expect(url.contains("duration=431"))
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Gili/1.0")
    }
}
