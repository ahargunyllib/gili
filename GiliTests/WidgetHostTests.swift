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

    // MARK: Tab order

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
    }

    @Test func savedOrderComesFirstAndNewWidgetsFollow() throws {
        let defaults = try defaults()
        defaults.set(["c", "a"], forKey: WidgetHost.orderKey)
        let host = WidgetHost(widgets: [FakeWidget(id: "a"), FakeWidget(id: "b"), FakeWidget(id: "c")], defaults: defaults)
        #expect(host.widgets.map(\.id) == ["c", "a", "b"])
    }

    @Test func movingATabIsSavedAndSurvivesARestart() throws {
        let defaults = try defaults()
        let make = { [FakeWidget(id: "a"), FakeWidget(id: "b"), FakeWidget(id: "c")] }
        let host = WidgetHost(widgets: make(), defaults: defaults)
        host.moveTab("c", toTabIndex: 0)
        #expect(host.tabWidgets.map(\.id) == ["c", "a", "b"])
        let again = WidgetHost(widgets: make(), defaults: defaults)
        #expect(again.widgets.map(\.id) == ["c", "a", "b"])
        again.resetOrder()
        #expect(again.widgets.map(\.id) == ["a", "b", "c"])
        #expect(again.isDefaultOrder)
    }

    @Test func movingATabSkipsHiddenOnes() throws {
        let host = WidgetHost(widgets: [FakeWidget(id: "a"), FakeWidget(id: "b"), FakeWidget(id: "c")], defaults: try defaults())
        host.setShowsTab(false, for: "b")
        host.moveTab("a", by: 1)
        #expect(host.tabWidgets.map(\.id) == ["c", "a"])
        host.moveTab("a", by: 1)
        #expect(host.tabWidgets.map(\.id) == ["c", "a"])
    }

    @Test func aHiddenTabStillPeeks() throws {
        let widget = FakeWidget(id: "music", priority: PeekPriority.nowPlaying)
        widget.showsPeek = true
        let host = WidgetHost(widgets: [widget], defaults: try defaults())
        host.setShowsTab(false, for: "music")
        #expect(host.tabWidgets.isEmpty)
        #expect(host.peekCandidates.count == 1)
    }

    @Test func aDraggedTabPassesTheMiddleOfTheOthers() {
        let frames: [String: CGRect] = [
            "a": CGRect(x: 0, y: 0, width: 30, height: 20),
            "b": CGRect(x: 30, y: 0, width: 100, height: 20),
            "c": CGRect(x: 130, y: 0, width: 30, height: 20),
        ]
        #expect(TabReorder.index(of: "a", at: 40, in: ["a", "b", "c"], frames: frames) == 0)
        #expect(TabReorder.index(of: "a", at: 90, in: ["a", "b", "c"], frames: frames) == 1)
        #expect(TabReorder.index(of: "a", at: 150, in: ["a", "b", "c"], frames: frames) == 2)
    }
}
