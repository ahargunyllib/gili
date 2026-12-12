import Foundation
import SwiftUI
import Testing
@testable import Gili

@Observable
private final class QuietWidget: GiliWidget {
    nonisolated let id: String
    let title = "Quiet"
    let symbol = "star"
    var isEnabled = true
    init(id: String) { self.id = id }
    func start() async {}
    func stop() {}
    func page() -> some View { Text(id) }
}

struct UsageTests {
    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "gili-tests-\(UUID().uuidString)"))
    }

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "gili-usage-\(UUID().uuidString).json")
    }

    @Test func countsAddUpOverARange() throws {
        let log = UsageLog(file: nil, defaults: try defaults())
        let now = Date.now
        let lastWeek = Calendar.current.date(byAdding: .day, value: -5, to: now)!
        let longAgo = Calendar.current.date(byAdding: .day, value: -60, to: now)!
        log.tabViewed("water", at: now)
        log.addTabTime("water", 30, at: now)
        log.record("water", "+1 glass", at: lastWeek)
        log.record("water", "+1 glass", at: longAgo)
        log.islandOpened(at: now)

        let today = log.total(lastDays: 0, now: now)
        #expect(today.islandOpens == 1)
        #expect(today.widgets["water"]?.tabSeconds == 30)
        #expect(today.widgets["water"]?.actions["+1 glass"] == nil)
        #expect(log.total(lastDays: 6, now: now).widgets["water"]?.actions["+1 glass"] == 1)
        #expect(log.total(lastDays: nil, now: now).widgets["water"]?.actions["+1 glass"] == 2)
    }

    @Test func peeksAndPopsAloneDontCountAsUse() throws {
        let log = UsageLog(file: nil, defaults: try defaults())
        log.addPeekTime("prayer", 600)
        log.popShown("prayer")
        let prayer = try #require(log.total(lastDays: 0).widgets["prayer"])
        #expect(!prayer.wasUsed)
        #expect(prayer.lastUsed == nil)
        log.popActionPressed("prayer")
        #expect(log.total(lastDays: 0).widgets["prayer"]?.wasUsed == true)
    }

    @Test func turnedOffCountsNothing() throws {
        let log = UsageLog(file: nil, defaults: try defaults())
        log.isOn = false
        log.record("shelf", "Add files")
        #expect(log.days.isEmpty)
    }

    @Test func survivesARestartAndResets() throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let defaults = try defaults()
        let log = UsageLog(file: file, defaults: defaults)
        log.record("tools", "Merge PDFs")
        log.save()
        let again = UsageLog(file: file, defaults: defaults)
        #expect(again.total(lastDays: 0).widgets["tools"]?.actions["Merge PDFs"] == 1)
        again.reset()
        #expect(UsageLog(file: file, defaults: defaults).days.isEmpty)
    }

    @Test func dailyOpensListOldestFirstWithEmptyDays() throws {
        let log = UsageLog(file: nil, defaults: try defaults())
        log.islandOpened()
        log.islandOpened()
        let points = log.dailyOpens(count: 3)
        #expect(points.map(\.opens) == [0, 0, 2])
    }

    @Test func theRecorderCountsOpensTabsAndPops() async throws {
        let log = UsageLog(file: nil, defaults: try defaults())
        let island = Island()
        let host = WidgetHost(widgets: [QuietWidget(id: "a"), QuietWidget(id: "b")], defaults: try defaults())
        let recorder = UsageRecorder(island: island, host: host, log: log)
        recorder.start()

        island.open(tab: "b")
        try await Task.sleep(for: .milliseconds(50))
        island.selectedTab = "a"
        try await Task.sleep(for: .milliseconds(50))
        island.pop(Pop(source: "b", title: "Hi"))
        island.close()
        try await Task.sleep(for: .milliseconds(50))
        recorder.flush()

        let today = log.total(lastDays: 0)
        #expect(today.islandOpens == 1)
        #expect(today.widgets["b"]?.tabViews == 1)
        #expect(today.widgets["a"]?.tabViews == 1)
        #expect(today.widgets["b"]?.pops == 1)
        #expect((today.widgets["b"]?.tabSeconds ?? 0) > 0)
    }

    @Test func turnOffWaitsUntilCountingCoversTheRange() throws {
        let log = UsageLog(file: nil, defaults: try defaults())
        let now = Date.now
        log.islandOpened(at: now)
        #expect(!log.hasCounted(days: 7, now: now))
        log.islandOpened(at: Calendar.current.date(byAdding: .day, value: -8, to: now)!)
        #expect(log.hasCounted(days: 7, now: now))
    }

    @Test func durationsReadShort() {
        #expect(UsageSettings.duration(0) == "–")
        #expect(UsageSettings.duration(42) == "42s")
        #expect(UsageSettings.duration(125) == "2m")
        #expect(UsageSettings.duration(3 * 3600 + 7 * 60) == "3h 7m")
    }
}
