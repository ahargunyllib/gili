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
