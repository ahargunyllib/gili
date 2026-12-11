import SwiftUI
import Testing
@testable import Gili

@Observable
private final class FakeWidget: GiliWidget {
    nonisolated let id: String
    let title = "Fake"
    let symbol = "star"
    var isEnabled: Bool
    var peekPriority: Int
    var showsPeek = false
    private(set) var starts = 0
    private(set) var stops = 0

    init(id: String, enabled: Bool = true, priority: Int = 0) {
        self.id = id
        self.isEnabled = enabled
        self.peekPriority = priority
    }

    func start() async { starts += 1 }
    func stop() { stops += 1 }

    var peek: PeekContent? {
        showsPeek ? PeekContent { Text(id) } trailing: { EmptyView() } : nil
    }

    func page() -> some View { Text(id) }
}

struct WidgetHostTests {
    @Test func enabledWidgetsKeepTabOrder() {
        let host = WidgetHost(widgets: [FakeWidget(id: "a"), FakeWidget(id: "b", enabled: false), FakeWidget(id: "c")])
        #expect(host.enabledWidgets.map(\.id) == ["a", "c"])
    }

    @Test func switchingOffStopsAndRemovesTheTab() {
        let widget = FakeWidget(id: "a")
        let host = WidgetHost(widgets: [widget])
        host.startEnabled()
        host.setEnabled(false, for: widget)
        #expect(widget.stops == 1)
        #expect(host.enabledWidgets.isEmpty)
    }

    @Test func peekCandidatesComeOnlyFromEnabledWidgetsWithAPeek() {
        let playing = FakeWidget(id: "music", priority: PeekPriority.nowPlaying)
        playing.showsPeek = true
        let quiet = FakeWidget(id: "quiet", priority: PeekPriority.prayerCountdown)
        let off = FakeWidget(id: "off", enabled: false, priority: PeekPriority.runningTask)
        off.showsPeek = true
        let host = WidgetHost(widgets: [playing, quiet, off])
        #expect(host.peekCandidates.map(\.priority) == [PeekPriority.nowPlaying])
    }

    @Test func storageKeysAreNamespacedByWidget() throws {
        let defaults = try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
        let storage = WidgetStorage(widgetID: "water", defaults: defaults)
        storage.set(3, for: "glasses")
        #expect(defaults.integer(forKey: "water.glasses") == 3)
        #expect(storage.int("glasses", default: 0) == 3)
        #expect(storage.bool("missing", default: true))
    }
}
