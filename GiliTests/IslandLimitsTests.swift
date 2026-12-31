import Foundation
import SwiftUI
import Testing
@testable import Gili

struct IslandLimitsTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private static let hour: TimeInterval = 3600
    private static let warning: Double = 30

    private let claude5h = LimitID("claude", "five_hour")
    private let claudeWeekly = LimitID("claude", "seven_day")
    private let codexWeekly = LimitID("codex", "secondary_window")

    private func storage() throws -> WidgetStorage {
        let defaults = try #require(UserDefaults(suiteName: "gili-island-limits-\(UUID().uuidString)"))
        return WidgetStorage(widgetID: "aiusage", defaults: defaults)
    }

    private func service(_ storage: WidgetStorage, island: Island = Island()) -> AIUsageService {
        AIUsageService(storage: storage, island: island, t3URL: URL(filePath: "/nonexistent"), providers: [])
    }

    /// A 5-hour percent limit near the end of its window, so it never burns fast.
    private func limit(_ id: LimitID, used percent: Double) -> PlanLimit {
        PlanLimit(id: id, title: id.key, percent: percent, resetsAt: now.addingTimeInterval(0.5 * Self.hour), window: 5 * Self.hour)
    }

    // MARK: Pins

    @Test func pinAndUnpin() {
        var pins = IslandPins()
        let layout = UsageLayout()
        pins.pin(claude5h, layout: layout)
        #expect(pins.contains(claude5h))
        // Pinning it again changes nothing.
        pins.pin(claude5h, layout: layout)
        let one: [LimitID] = [claude5h]
        #expect(pins.ids == one)
        pins.unpin(claude5h)
        #expect(pins.ids.isEmpty)
    }

    @Test func aThirdPinReplacesTheOldest() {
        var pins = IslandPins()
        let layout = UsageLayout()
        pins.pin(claude5h, layout: layout)
        pins.pin(claudeWeekly, layout: layout)
        #expect(pins.replaced(by: codexWeekly, layout: layout) == claude5h)
        #expect(pins.replaced(by: claudeWeekly, layout: layout) == nil)
        pins.pin(codexWeekly, layout: layout)
        let expected: [LimitID] = [claudeWeekly, codexWeekly]
        #expect(pins.ids == expected)
    }

    @Test func aHiddenLimitCantBePinnedAndDropsOffWhenHidden() {
        var pins = IslandPins()
        var layout = UsageLayout()
        layout.setShowsLimit(false, claude5h)
        pins.pin(claude5h, layout: layout)
        #expect(pins.ids.isEmpty)
        #expect(!IslandPins.canPin(claude5h, layout: layout))

        // A pinned limit leaves the island while it, or its card, is hidden.
        layout = UsageLayout()
        pins.pin(claude5h, layout: layout)
        pins.pin(codexWeekly, layout: layout)
        layout.setShowsLimit(false, claude5h)
        let shown: [LimitID] = [codexWeekly]
        #expect(pins.shown(in: layout) == shown)
        layout.setShowsCard(false, "codex")
        #expect(pins.shown(in: layout).isEmpty)

        // A hidden pin gives up its place first.
        layout = UsageLayout()
        layout.setShowsLimit(false, claude5h)
        pins.pin(claudeWeekly, layout: layout)
        let kept: [LimitID] = [codexWeekly, claudeWeekly]
        #expect(pins.ids == kept)
    }

    @Test func pinsAreSavedAndHidingAPinnedLimitTakesItOffTheIsland() throws {
        let storage = try storage()
        let first = service(storage)
        first.pin(claude5h)
        first.pin(codexWeekly)
        let second = service(storage)
        #expect(second.isPinned(claude5h) && second.isPinned(codexWeekly))

        second.setShowsLimit(false, claude5h)
        #expect(!second.canPin(claude5h))
        let shown: [LimitID] = [codexWeekly]
        #expect(second.pins.shown(in: second.layout) == shown)
    }

    // MARK: The idle look

    @Test func theIdleLookShowsEachPinWithItsReading() {
        let usage = PlanUsage(plan: nil, limits: [limit(claude5h, used: 82), limit(claudeWeekly, used: 40)], fetchedAt: now)
        let readings: [String: PlanUsage] = ["claude": usage]
        let pinned = IslandPins.limits([claudeWeekly, claude5h, codexWeekly], reading: { readings[$0] }, warningLevel: Self.warning, now: now)
        // The Codex pin has no reading, so it leaves no gap.
        let ids: [LimitID] = [claudeWeekly, claude5h]
        #expect(pinned.map(\.id) == ids)
        #expect(!pinned[0].isRunningOut)
        #expect(pinned[1].isRunningOut)
        #expect(pinned[1].limit.shortAmountText(.left) == "18%")
        #expect(pinned[1].limit.shortAmountText(.used) == "82%")
    }

    @MainActor
    @Test func withNothingPinnedTheIslandStaysPlain() {
        #expect(IslandLimitsView.content([], amount: .left, blurs: false) == nil)
        #expect(IdleLook.aiLimits.candidate(geometry: { nil }, aiLimits: { nil }) == nil)
        let one = PinnedLimit(limit: limit(claude5h, used: 10), isRunningOut: false)
        let content = IslandLimitsView.content([one], amount: .left, blurs: false)
        let idle = IdleLook.aiLimits.candidate(geometry: { nil }, aiLimits: { content })
        #expect(idle?.priority == PeekPriority.idle)
    }

    @MainActor
    @Test func theServiceGivesTheLookFromItsPins() throws {
        let service = service(try storage())
        service.loadSample()
        // The sample pins the Claude 5-hour, which is running out, and the Codex weekly.
        let ids: [LimitID] = [claude5h, codexWeekly]
        #expect(service.pinnedLimits().map(\.id) == ids)
        #expect(service.islandLimits != nil)
        service.unpin(claude5h)
        service.unpin(codexWeekly)
        #expect(service.islandLimits == nil)
    }

    // MARK: The peek

    @Test func onlyARunningOutPinPeeks() {
        let fine = PinnedLimit(limit: limit(claude5h, used: 10), isRunningOut: false)
        let low = PinnedLimit(limit: limit(codexWeekly, used: 90), isRunningOut: true)
        #expect(!IslandPins.peeks([]))
        #expect(!IslandPins.peeks([fine]))
        #expect(IslandPins.peeks([fine, low]))
    }

    @Test func theRunningOutPeekIsLowPriority() {
        #expect(PeekPriority.aiRunningOut < PeekPriority.nowPlaying)
        #expect(PeekPriority.aiRunningOut < PeekPriority.prayerCountdown)
        #expect(PeekPriority.aiRunningOut < PeekPriority.runningTask)
        #expect(PeekPriority.aiRunningOut > PeekPriority.markets)
        #expect(PeekPriority.aiRunningOut > PeekPriority.idle)
    }

    @MainActor
    @Test func theWidgetPeeksWhileAPinRunsOut() throws {
        let service = service(try storage())
        service.loadSample()
        #expect(service.runningOutPeek != nil)
        // Without the Claude 5-hour, nothing pinned runs out.
        service.unpin(claude5h)
        #expect(service.runningOutPeek == nil)
        #expect(service.islandLimits != nil)
    }

    // MARK: Reading in the background

    @Test func backgroundReadsOnlyForAVisibleToolCardPin() {
        var layout = UsageLayout()
        var pins = IslandPins()
        #expect(!pins.needsBackgroundReads(layout: layout))
        // Claude polls on its own.
        pins.pin(claude5h, layout: layout)
        #expect(!pins.needsBackgroundReads(layout: layout))
        pins.pin(codexWeekly, layout: layout)
        #expect(pins.needsBackgroundReads(layout: layout))
        layout.setShowsCard(false, "codex")
        #expect(!pins.needsBackgroundReads(layout: layout))
    }

    @Test func theServiceReadsInTheBackgroundOnlyWhenNeeded() throws {
        let service = service(try storage())
        #expect(!service.readsInBackground)
        service.pin(claude5h)
        #expect(!service.readsInBackground)
        service.pin(codexWeekly)
        #expect(service.readsInBackground)
        service.unpin(codexWeekly)
        #expect(!service.readsInBackground)
    }

    // MARK: Privacy

    @Test func theClosedIslandWatchesForAShareOnlyWithAMoneyPin() throws {
        let island = Island()
        island.captureProbe = FixedCaptureProbe(captured: true)
        let service = service(try storage(), island: island)
        service.loadSample()
        #expect(!island.privatePeek)
        #expect(!service.blursPrivate)

        let extra = LimitID("claude", ClaudeLimits.extraKey)
        service.pin(extra)
        #expect(island.privatePeek)
        #expect(service.blursPrivate)

        service.privacyMode = false
        #expect(!island.privatePeek)
        #expect(!service.blursPrivate)
    }
}
