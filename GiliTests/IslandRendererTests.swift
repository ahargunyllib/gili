import AppKit
import SwiftUI
import Testing
@testable import Gili

/// A widget with a peek and a page, that counts its sample loads.
private final class SampleWidget: GiliWidget {
    nonisolated let id = "sample"
    let title = "Sample"
    let symbol = "star"
    var isEnabled = true
    var samples = 0

    func start() async {}
    func stop() {}

    var peekPriority: Int { 10 }
    var peek: PeekContent? {
        samples > 0 ? PeekContent { Text("A") } trailing: { Text("B") } : nil
    }

    func page() -> some View { Text("Page") }
    func loadSample() { samples += 1 }
}

struct IslandRendererTests {
    @Test func drawsEveryStateIntoTheFolder() throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
        let widget = SampleWidget()
        let island = Island()
        let host = WidgetHost(widgets: [widget], defaults: defaults)
        let renderer = IslandRenderer(island: island, host: host, settings: AppSettings(defaults: defaults))
        let folder = URL.temporaryDirectory.appending(path: "gili-render-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }

        let names = try renderer.render(to: folder)

        // The AI page's private picture needs the AI widget; the private pop draws anyway.
        let expected = ["closed.png", "peek-sample.png", "idle-clock.png", "idle-eyes.png", "idle-status.png", "pop.png", "page-sample.png", "pop-private.png"]
        #expect(names == expected)
        #expect(widget.samples == 1)
        #expect(island.mode == .closed)
        let closed = try #require(NSImage(contentsOf: folder.appending(path: "closed.png")))
        let page = try #require(NSImage(contentsOf: folder.appending(path: "page-sample.png")))
        #expect(page.size.width > closed.size.width)
    }
}
