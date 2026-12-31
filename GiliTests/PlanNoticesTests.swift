import Foundation
import Testing
@testable import Gili

struct PlanNoticesTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private static let hour: TimeInterval = 3600
    private static let day: TimeInterval = 86_400

    /// A 5-hour limit that resets at `resetsAt`, 3 hours from `start` unless given.
    private func limit(_ percent: Double, id: String = "five_hour", resetsAt: Date? = nil, window: TimeInterval? = 5 * hour) -> PlanLimit {
        PlanLimit(id: LimitID("tool", id), title: "5-hour", percent: percent, resetsAt: resetsAt ?? start.addingTimeInterval(3 * Self.hour), window: window)
    }

    private func read(_ limits: [PlanLimit] = [], _ balances: [PlanBalance] = []) -> PlanUsage {
        PlanUsage(plan: nil, limits: limits, balances: balances, fetchedAt: start)
    }

    private func settings(_ change: (inout PlanNoticeSettings) -> Void) -> PlanNoticeSettings {
        var settings = PlanNoticeSettings()
        change(&settings)
        return settings
    }

    private func storage() throws -> WidgetStorage {
        let defaults = try #require(UserDefaults(suiteName: "gili-notices-\(UUID().uuidString)"))
        return WidgetStorage(widgetID: "aiusage", defaults: defaults)
    }

    // MARK: Levels

    @Test func noticesAreOffByDefault() {
        var memory = NoticeMemory()
        let found = PlanNotice.notices(from: read([limit(60)]), to: read([limit(100)]), settings: PlanNoticeSettings(), memory: &memory, now: start)
        #expect(found.isEmpty)
        #expect(!PlanNoticeSettings().anyOn)
    }

    @Test func warningPopsWhenItsLevelIsCrossed() {
        let settings = settings { $0.warning = true }
        var memory = NoticeMemory()
        let expected: [PlanNotice] = [.warning(limit: "5-hour", left: 29)]
        #expect(PlanNotice.notices(from: read([limit(65)]), to: read([limit(71)]), settings: settings, memory: &memory, now: start) == expected)
        #expect(PlanNotice.notices(from: read([limit(71)]), to: read([limit(75)]), settings: settings, memory: &memory, now: start).isEmpty)
        // The first read after launch has no old read, so nothing crosses.
        var fresh = NoticeMemory()
        #expect(PlanNotice.notices(from: nil, to: read([limit(90)]), settings: settings, memory: &fresh, now: start).isEmpty)
    }

    @Test func eachNoticePopsOncePerWindow() {
        let settings = settings { $0.warning = true }
        var memory = NoticeMemory()
        let first = PlanNotice.notices(from: read([limit(65)]), to: read([limit(71)]), settings: settings, memory: &memory, now: start)
        #expect(first.count == 1)
        // Back above the level and down again in the same window: no second pop, even if
        // the reset moved by a minute.
        let moved = start.addingTimeInterval(3 * Self.hour + 60)
        let again = PlanNotice.notices(from: read([limit(60, resetsAt: moved)]), to: read([limit(72, resetsAt: moved)]), settings: settings, memory: &memory, now: start)
        #expect(again.isEmpty)
        // The next window pops again.
        let next = start.addingTimeInterval(8 * Self.hour)
        let later = start.addingTimeInterval(4 * Self.hour)
        let expected: [PlanNotice] = [.warning(limit: "5-hour", left: 30)]
        #expect(PlanNotice.notices(from: read([limit(10, resetsAt: next)]), to: read([limit(70, resetsAt: next)]), settings: settings, memory: &memory, now: later) == expected)
    }

    @Test func pastWindowsAreForgotten() {
        let settings = settings { $0.warning = true }
        var memory = NoticeMemory()
        _ = PlanNotice.notices(from: read([limit(65)]), to: read([limit(71)]), settings: settings, memory: &memory, now: start)
        #expect(memory.popped.count == 1)
        _ = PlanNotice.notices(from: read(), to: read(), settings: settings, memory: &memory, now: start.addingTimeInterval(4 * Self.hour))
        #expect(memory.popped.isEmpty)
    }

    @Test func aDropPastTwoLevelsPopsOnlyTheLower() {
        let settings = settings {
            $0.warning = true
            $0.critical = true
        }
        var memory = NoticeMemory()
        let critical: [PlanNotice] = [.critical(limit: "5-hour", left: 5)]
        #expect(PlanNotice.notices(from: read([limit(60)]), to: read([limit(95)]), settings: settings, memory: &memory, now: start) == critical)
        // The warning it skipped doesn't pop later in the window.
        #expect(PlanNotice.notices(from: read([limit(60)]), to: read([limit(75)]), settings: settings, memory: &memory, now: start).isEmpty)

        // One level at a time, each pops.
        var steps = NoticeMemory()
        let warning: [PlanNotice] = [.warning(limit: "5-hour", left: 25)]
        let thenCritical: [PlanNotice] = [.critical(limit: "5-hour", left: 8)]
        #expect(PlanNotice.notices(from: read([limit(60)]), to: read([limit(75)]), settings: settings, memory: &steps, now: start) == warning)
        #expect(PlanNotice.notices(from: read([limit(75)]), to: read([limit(92)]), settings: settings, memory: &steps, now: start) == thenCritical)
    }

    @Test func runningOutIsTheLowestLevel() {
        let all = settings {
            $0.warning = true
            $0.critical = true
            $0.ranOut = true
        }
        var memory = NoticeMemory()
        let ranOut: [PlanNotice] = [.ranOut(limit: "5-hour")]
        #expect(PlanNotice.notices(from: read([limit(50)]), to: read([limit(100)]), settings: all, memory: &memory, now: start) == ranOut)

        // With only the warning on, a drop past both levels still pops the warning.
        let warningOnly = settings { $0.warning = true }
        var other = NoticeMemory()
        let warning: [PlanNotice] = [.warning(limit: "5-hour", left: 5)]
        #expect(PlanNotice.notices(from: read([limit(50)]), to: read([limit(95)]), settings: warningOnly, memory: &other, now: start) == warning)
    }

    @Test func backAfterItsReset() {
        let settings = settings { $0.backAfterReset = true }
        var memory = NoticeMemory()
        let next = start.addingTimeInterval(5 * Self.hour)
        let back: [PlanNotice] = [.back(limit: "5-hour")]
        #expect(PlanNotice.notices(from: read([limit(100)]), to: read([limit(0, resetsAt: next)]), settings: settings, memory: &memory, now: start) == back)
        #expect(PlanNotice.notices(from: read([limit(100)]), to: read([limit(2, resetsAt: next)]), settings: settings, memory: &memory, now: start).isEmpty)
    }

    @Test func lowBalanceOnlyForDollars() {
        let settings = settings { $0.lowBalance = true }
        var memory = NoticeMemory()
        let dollars = { PlanBalance(id: LimitID("openrouter", "balance"), amount: $0, unit: .dollars) }
        let low: [PlanNotice] = [.lowBalance(amount: 0.8)]
        #expect(PlanNotice.notices(from: read([], [dollars(1.5)]), to: read([], [dollars(0.8)]), settings: settings, memory: &memory, now: start) == low)
        #expect(PlanNotice.notices(from: read([], [dollars(0.8)]), to: read([], [dollars(0.5)]), settings: settings, memory: &memory, now: start).isEmpty)
        let credits = { PlanBalance(id: LimitID("codex", "credits"), amount: $0, unit: .count("credits")) }
        #expect(PlanNotice.notices(from: read([], [credits(3)]), to: read([], [credits(0.5)]), settings: settings, memory: &memory, now: start).isEmpty)
    }

    @Test func limitsWithoutAPercentNeverPop() {
        let settings = settings {
            $0.ranOut = true
            $0.useItOrLoseIt = true
        }
        var memory = NoticeMemory()
        let spend = { PlanLimit(id: LimitID("x", "spend"), title: "Spend", unit: .dollars, used: $0, cap: nil, resetsAt: nil, window: nil) }
        #expect(PlanNotice.notices(from: read([spend(50)]), to: read([spend(500)]), settings: settings, memory: &memory, now: start).isEmpty)
    }

    @Test func noticesMatchLimitsById() {
        let settings = settings { $0.ranOut = true }
        var memory = NoticeMemory()
        // A limit the old read didn't have never crosses, even at 100%.
        #expect(PlanNotice.notices(from: read([limit(50, id: "a")]), to: read([limit(100, id: "b")]), settings: settings, memory: &memory, now: start).isEmpty)
    }

    // MARK: Burning fast

    @Test func burningFastPopsAgainOnlyAfterFallingBackTo90() {
        let settings = settings { $0.burningFast = true }
        var memory = NoticeMemory()
        let window = 5 * Self.hour
        // Each window ends 5 hours after the one before.
        let resets = (1...4).map { start.addingTimeInterval(Double($0) * window) }
        func check(_ used: Double, window index: Int, elapsed: Double) -> [PlanNotice] {
            let now = resets[index].addingTimeInterval(-window * (1 - elapsed))
            return PlanNotice.notices(from: nil, to: read([limit(used, resetsAt: resets[index])]), settings: settings, memory: &memory, now: now)
        }

        // Window 1: halfway with 60% used ends near 120%, so it pops, once.
        let first = check(60, window: 0, elapsed: 0.5)
        #expect(first.count == 1)
        #expect(check(62, window: 0, elapsed: 0.55).isEmpty)
        // Ends near 91%: not back to 90% yet.
        #expect(check(73, window: 0, elapsed: 0.8).isEmpty)
        #expect(memory.burning.contains(LimitID("tool", "five_hour")))

        // Window 2: burning fast again, but it never fell back to 90%, so no pop.
        #expect(check(60, window: 1, elapsed: 0.5).isEmpty)
        // Ends near 88%: back under 90%, so it's armed again.
        #expect(check(53, window: 1, elapsed: 0.6).isEmpty)
        #expect(!memory.burning.contains(LimitID("tool", "five_hour")))
        // Burning again in the same window: it popped no burning fast in window 2 yet, so it pops.
        let second = check(80, window: 1, elapsed: 0.7)
        #expect(second.count == 1)

        // Back to 90% and burning again in the same window: still once per window.
        #expect(check(81, window: 1, elapsed: 0.95).isEmpty)
        #expect(!memory.burning.contains(LimitID("tool", "five_hour")))
        #expect(check(99, window: 1, elapsed: 0.96).isEmpty)

        // Window 3 pops: it fell back to 90% in window 2 and burns fast again.
        let third = check(60, window: 2, elapsed: 0.5)
        #expect(third.count == 1)
    }

    @Test func burningFastSaysWhenItRunsOut() {
        let settings = settings { $0.burningFast = true }
        var memory = NoticeMemory()
        // Halfway through a 5-hour window with 60% used, the last 40% takes 2.5h × 40 / 60 = 100 minutes.
        let now = start.addingTimeInterval(0.5 * Self.hour)
        let found = PlanNotice.notices(from: nil, to: read([limit(60)]), settings: settings, memory: &memory, now: now)
        let expected: [PlanNotice] = [.burningFast(limit: "5-hour", runsOutAt: now.addingTimeInterval(100 * 60))]
        #expect(found == expected)
    }

    // MARK: Use it or lose it

    @Test func useItOrLoseItRules() {
        let weekly = 7 * Self.day
        let soon = start.addingTimeInterval(20 * Self.hour)
        let later = start.addingTimeInterval(25 * Self.hour)
        let yes = PlanLimit(id: LimitID("tool", "weekly"), title: "Weekly", percent: 30, resetsAt: soon, window: weekly)
        #expect(PlanNotice.isUseItOrLoseIt(yes, now: start))
        // The reset is more than 24 hours away.
        var farReset = yes
        farReset.resetsAt = later
        #expect(!PlanNotice.isUseItOrLoseIt(farReset, now: start))
        // Exactly half left is not more than half.
        var half = yes
        half.used = 50
        #expect(!PlanNotice.isUseItOrLoseIt(half, now: start))
        // A one-day window is not longer than a day.
        var daily = yes
        daily.window = Self.day
        #expect(!PlanNotice.isUseItOrLoseIt(daily, now: start))
        var noWindow = yes
        noWindow.window = nil
        #expect(!PlanNotice.isUseItOrLoseIt(noWindow, now: start))
        // Dollar caps never count; other counts do.
        let dollars = PlanLimit(id: LimitID("tool", "extra"), title: "Extra", unit: .dollars, used: 10, cap: 100, resetsAt: soon, window: 30 * Self.day)
        #expect(!PlanNotice.isUseItOrLoseIt(dollars, now: start))
        let requests = PlanLimit(id: LimitID("tool", "requests"), title: "Requests", unit: .count("requests"), used: 10, cap: 100, resetsAt: soon, window: 30 * Self.day)
        #expect(PlanNotice.isUseItOrLoseIt(requests, now: start))
    }

    @Test func useItOrLoseItPopsOncePerWindow() {
        let settings = settings { $0.useItOrLoseIt = true }
        var memory = NoticeMemory()
        let soon = start.addingTimeInterval(20 * Self.hour)
        let weekly = PlanLimit(id: LimitID("tool", "weekly"), title: "Weekly", percent: 30, resetsAt: soon, window: 7 * Self.day)
        let expected: [PlanNotice] = [.useItOrLoseIt(limit: "Weekly", left: 70, resetsAt: soon)]
        // It looks at the new read alone, so the first read pops it too.
        #expect(PlanNotice.notices(from: nil, to: read([weekly]), settings: settings, memory: &memory, now: start) == expected)
        #expect(PlanNotice.notices(from: read([weekly]), to: read([weekly]), settings: settings, memory: &memory, now: start.addingTimeInterval(Self.hour)).isEmpty)
    }

    // MARK: Hidden limits

    @Test func hiddenLimitsNeverPop() {
        let settings = settings {
            $0.warning = true
            $0.critical = true
            $0.burningFast = true
            $0.useItOrLoseIt = true
            $0.ranOut = true
        }
        var layout = UsageLayout()
        layout.setShowsLimit(false, LimitID("tool", "five_hour"))
        layout.setShowsLimit(false, LimitID("tool", "weekly"))
        var memory = NoticeMemory()
        let soon = start.addingTimeInterval(20 * Self.hour)
        let weekly = PlanLimit(id: LimitID("tool", "weekly"), title: "Weekly", percent: 30, resetsAt: soon, window: 7 * Self.day)
        let now = start.addingTimeInterval(0.5 * Self.hour)
        let found = PlanNotice.notices(from: read([limit(10)]), to: read([limit(95), weekly]), settings: settings, layout: layout, memory: &memory, now: now)
        #expect(found.isEmpty)
        #expect(memory == NoticeMemory())
    }

    // MARK: Settings

    @Test func criticalStaysFivePointsUnderTheWarning() {
        var settings = PlanNoticeSettings()
        #expect(settings.warningLevel == 30)
        #expect(settings.criticalLevel == 10)
        settings.criticalLevel = 25
        #expect(settings.criticalLevel == 25)
        settings.warningLevel = 20
        #expect(settings.criticalLevel == 15)
        settings.criticalLevel = 25
        #expect(settings.criticalLevel == 15)
        settings.criticalLevel = 0
        #expect(settings.criticalLevel == 5)
        settings.warningLevel = 90
        #expect(settings.warningLevel == 70)
        let range: ClosedRange<Double> = 5...25
        #expect(settings.criticalLevels == range)
    }

    @Test func settingsSurviveSaving() throws {
        var settings = PlanNoticeSettings()
        settings.warning = true
        settings.warningLevel = 45
        settings.critical = true
        settings.criticalLevel = 20
        settings.burningFast = true
        settings.useItOrLoseIt = true
        settings.backAfterReset = true
        let again = try JSONDecoder().decode(PlanNoticeSettings.self, from: JSONEncoder().encode(settings))
        #expect(again == settings)

        let saved = Data(#"{"warning":true,"warningLevel":20,"critical":true,"criticalLevel":25}"#.utf8)
        let clamped = try JSONDecoder().decode(PlanNoticeSettings.self, from: saved)
        #expect(clamped.criticalLevel == 15)
    }

    @Test func nearlyUsedUpBecomesWarning() throws {
        func migrated(_ json: String) throws -> PlanNoticeSettings {
            try JSONDecoder().decode(PlanNoticeSettings.self, from: Data(json.utf8))
        }
        let on = try migrated(#"{"nearlyUsed":true,"threshold":60,"ranOut":true,"backAfterReset":false,"lowBalance":true}"#)
        #expect(on.warning)
        #expect(on.warningLevel == 40)
        #expect(on.ranOut)
        #expect(on.lowBalance)
        #expect(!on.critical)
        #expect(!on.burningFast)
        // 80% used is 20% left; 95% used is under the lowest warning, so it clamps to 20.
        #expect(try migrated(#"{"nearlyUsed":true,"threshold":80}"#).warningLevel == 20)
        #expect(try migrated(#"{"nearlyUsed":true,"threshold":95}"#).warningLevel == 20)
        #expect(try migrated(#"{"nearlyUsed":true,"threshold":25}"#).warningLevel == 70)
        let off = try migrated(#"{"nearlyUsed":false,"threshold":50}"#)
        #expect(!off.warning)
        #expect(off.warningLevel == 50)
    }

    @Test func theServiceMigratesTheSavedSetting() throws {
        let storage = try storage()
        storage.set(Data(#"{"nearlyUsed":true,"threshold":70,"ranOut":false,"backAfterReset":true,"lowBalance":false}"#.utf8), for: "notices")
        let service = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"))
        #expect(service.notices.warning)
        #expect(service.notices.warningLevel == 30)
        #expect(service.notices.backAfterReset)
    }

    @Test func noticeSettingsAreSaved() throws {
        let storage = try storage()
        let service = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"))
        #expect(!service.notices.anyOn)
        service.notices.ranOut = true
        service.notices.warningLevel = 50
        let again = AIUsageService(storage: storage, island: Island(), t3URL: URL(filePath: "/nonexistent"))
        #expect(again.notices.ranOut)
        #expect(again.notices.warningLevel == 50)
    }

    // MARK: Relaunch

    @Test func whatPoppedStaysPoppedAcrossARelaunch() throws {
        let storage = try storage()
        let island = Island()
        let service = AIUsageService(storage: storage, island: island, t3URL: URL(filePath: "/nonexistent"), providers: [])
        service.notices.warning = true
        service.notices.useItOrLoseIt = true
        let soon = start.addingTimeInterval(20 * Self.hour)
        let weekly = PlanLimit(id: LimitID("tool", "weekly"), title: "Weekly", percent: 30, resetsAt: soon, window: 7 * Self.day)
        service.popNotices(card: "tool", old: read([limit(65)]), new: read([limit(71), weekly]), now: start)
        #expect(island.currentPop?.detail == "29% left")

        // After a relaunch, the same crossing against an old cache, and the first read, pop nothing.
        let relaunched = Island()
        let again = AIUsageService(storage: storage, island: relaunched, t3URL: URL(filePath: "/nonexistent"), providers: [])
        again.popNotices(card: "tool", old: read([limit(65)]), new: read([limit(71), weekly]), now: start)
        again.popNotices(card: "tool", old: nil, new: read([limit(72), weekly]), now: start)
        #expect(relaunched.currentPop == nil)
    }
}
