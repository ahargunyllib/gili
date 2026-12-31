import Foundation

/// The notices for AI limits. All off by default.
///
/// Levels are in percent left. The priority groups read `warningLevel` too: a limit at or
/// under it is running out.
nonisolated struct PlanNoticeSettings: Equatable, Sendable {
    static let warningRange: ClosedRange<Double> = 20...70
    static let criticalRange: ClosedRange<Double> = 5...25
    /// The critical level stays at least this many points under the warning level.
    static let levelGap: Double = 5
    static let levelStep: Double = 5

    var warning = false
    /// Pops when a limit falls to this percent left.
    var warningLevel: Double = 30 {
        didSet {
            warningLevel = warningLevel.clamped(to: Self.warningRange)
            criticalLevel = min(criticalLevel, warningLevel - Self.levelGap)
        }
    }

    var critical = false
    /// Pops when a limit falls to this percent left. Always at least 5 points under the warning.
    var criticalLevel: Double = 10 {
        didSet { criticalLevel = criticalLevel.clamped(to: criticalLevels) }
    }

    var burningFast = false
    var useItOrLoseIt = false
    var ranOut = false
    var backAfterReset = false
    var lowBalance = false

    var anyOn: Bool { warning || critical || burningFast || useItOrLoseIt || ranOut || backAfterReset || lowBalance }

    /// The levels critical may take under the current warning level.
    var criticalLevels: ClosedRange<Double> {
        Self.criticalRange.lowerBound...max(Self.criticalRange.lowerBound, min(Self.criticalRange.upperBound, warningLevel - Self.levelGap))
    }
}

extension PlanNoticeSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case warning, warningLevel, critical, criticalLevel, burningFast, useItOrLoseIt, ranOut, backAfterReset, lowBalance
    }

    /// The keys saved before #156, when one "nearly used up" notice popped at a percent used.
    private enum LegacyKeys: String, CodingKey {
        case nearlyUsed, threshold
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        ranOut = try container.decodeIfPresent(Bool.self, forKey: .ranOut) ?? false
        backAfterReset = try container.decodeIfPresent(Bool.self, forKey: .backAfterReset) ?? false
        lowBalance = try container.decodeIfPresent(Bool.self, forKey: .lowBalance) ?? false
        burningFast = try container.decodeIfPresent(Bool.self, forKey: .burningFast) ?? false
        useItOrLoseIt = try container.decodeIfPresent(Bool.self, forKey: .useItOrLoseIt) ?? false
        critical = try container.decodeIfPresent(Bool.self, forKey: .critical) ?? false
        if container.contains(.warning) {
            warning = try container.decode(Bool.self, forKey: .warning)
            warningLevel = try container.decodeIfPresent(Double.self, forKey: .warningLevel) ?? warningLevel
        } else {
            // "Nearly used up" becomes Warning: on or off as it was, its percent used turned into percent left.
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            warning = try legacy.decodeIfPresent(Bool.self, forKey: .nearlyUsed) ?? false
            if let threshold = try legacy.decodeIfPresent(Double.self, forKey: .threshold) {
                warningLevel = ((100 - threshold) / Self.levelStep).rounded() * Self.levelStep
            }
        }
        criticalLevel = try container.decodeIfPresent(Double.self, forKey: .criticalLevel) ?? criticalLevel
        // Observers don't run in an initializer, so keep the levels in range here.
        warningLevel = warningLevel.clamped(to: Self.warningRange)
        criticalLevel = criticalLevel.clamped(to: criticalLevels)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(warning, forKey: .warning)
        try container.encode(warningLevel, forKey: .warningLevel)
        try container.encode(critical, forKey: .critical)
        try container.encode(criticalLevel, forKey: .criticalLevel)
        try container.encode(burningFast, forKey: .burningFast)
        try container.encode(useItOrLoseIt, forKey: .useItOrLoseIt)
        try container.encode(ranOut, forKey: .ranOut)
        try container.encode(backAfterReset, forKey: .backAfterReset)
        try container.encode(lowBalance, forKey: .lowBalance)
    }
}

private extension Double {
    nonisolated func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

/// What has popped already, saved so a relaunch doesn't pop it again.
nonisolated struct NoticeMemory: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case warning, critical, burningFast, useItOrLoseIt, ranOut, back
    }

    /// One notice that popped in a limit's window, named by the window's reset.
    struct Entry: Codable, Equatable, Sendable {
        var limit: LimitID
        var kind: Kind
        var resetsAt: Date
    }

    /// Two resets this close are one window. Some sources work the reset out from "resets
    /// in N seconds", so it moves a little between reads.
    static let sameWindow: TimeInterval = 10 * 60

    var popped: [Entry] = []
    /// Limits that popped burning fast and haven't fallen back to 90% since.
    var burning: Set<LimitID> = []

    /// True when this notice popped already in the limit's current window.
    /// A limit without a reset has no window, so only its crossings count.
    func hasPopped(_ kind: Kind, _ limit: PlanLimit) -> Bool {
        guard let resetsAt = limit.resetsAt else { return false }
        return popped.contains {
            $0.limit == limit.id && $0.kind == kind && abs($0.resetsAt.timeIntervalSince(resetsAt)) < Self.sameWindow
        }
    }

    mutating func record(_ kind: Kind, _ limit: PlanLimit) {
        guard let resetsAt = limit.resetsAt, !hasPopped(kind, limit) else { return }
        popped.append(Entry(limit: limit.id, kind: kind, resetsAt: resetsAt))
    }

    /// Drops the windows that are over.
    mutating func forgetPast(now: Date) {
        popped.removeAll { $0.resetsAt.addingTimeInterval(Self.sameWindow) < now }
    }
}

/// One notice to pop.
nonisolated enum PlanNotice: Equatable, Sendable {
    case warning(limit: String, left: Double)
    case critical(limit: String, left: Double)
    case burningFast(limit: String, runsOutAt: Date)
    case useItOrLoseIt(limit: String, left: Double, resetsAt: Date)
    case ranOut(limit: String)
    case back(limit: String)
    case lowBalance(amount: Double)

    /// True when the pop's detail shows money, so it blurs in privacy mode. The others show
    /// percents and times only.
    var isPrivate: Bool {
        if case .lowBalance = self { return true }
        return false
    }

    /// A burning-fast limit pops again only once its projection falls back to this percent used.
    static let burningRearm: Double = 90
    /// Use it or lose it: the reset is closer than this, and the window is longer.
    static let loseItWithin: TimeInterval = 24 * 3600
    /// Use it or lose it: more than this percent is left.
    static let loseItLeft: Double = 50

    /// Compares two reads of one card and returns what to pop. `memory` keeps what popped,
    /// so each notice pops once per reset window, across relaunches too.
    ///
    /// Warning, critical, ran out and back pop when a line is crossed, so the first read after
    /// launch (no old read) never pops them. A drop that crosses more than one level pops only
    /// the lowest. Burning fast and use it or lose it look at the new read alone.
    /// Limits without a percent never pop, and neither do hidden limits, nor anything on a hidden card.
    static func notices(
        from old: PlanUsage?,
        to new: PlanUsage,
        settings: PlanNoticeSettings,
        layout: UsageLayout = UsageLayout(),
        memory: inout NoticeMemory,
        now: Date = .now
    ) -> [PlanNotice] {
        memory.forgetPast(now: now)
        var notices: [PlanNotice] = []
        let before = Dictionary((old?.limits ?? []).compactMap { limit in limit.percent.map { (limit.id, $0) } }, uniquingKeysWith: { first, _ in first })
        for limit in new.limits where layout.isVisible(limit.id) {
            guard let percent = limit.percent else { continue }
            let left = 100 - percent
            if let was = before[limit.id] {
                notices += crossings(of: limit, wasLeft: 100 - was, left: left, settings: settings, memory: &memory)
            }
            if settings.burningFast, let notice = burningFast(limit, now: now, memory: &memory) {
                notices.append(notice)
            }
            if settings.useItOrLoseIt, isUseItOrLoseIt(limit, now: now), !memory.hasPopped(.useItOrLoseIt, limit), let resetsAt = limit.resetsAt {
                memory.record(.useItOrLoseIt, limit)
                notices.append(.useItOrLoseIt(limit: limit.title, left: left, resetsAt: resetsAt))
            }
        }
        if settings.lowBalance, let old {
            let before = Dictionary(old.balances.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for balance in new.balances where layout.isVisible(balance.id) {
                guard let was = before[balance.id], was.isDollars, balance.isDollars, was.amount >= 1, balance.amount < 1 else { continue }
                notices.append(.lowBalance(amount: balance.amount))
            }
        }
        return notices
    }

    /// The levels crossed since the old read. Only the lowest one that is on pops; the higher
    /// ones count as popped, so they don't pop later in the window.
    private static func crossings(of limit: PlanLimit, wasLeft: Double, left: Double, settings: PlanNoticeSettings, memory: inout NoticeMemory) -> [PlanNotice] {
        var notices: [PlanNotice] = []
        if settings.backAfterReset && wasLeft <= 0 && left > 0 && !memory.hasPopped(.back, limit) {
            memory.record(.back, limit)
            notices.append(.back(limit: limit.title))
        }
        func crossed(_ level: Double) -> Bool { wasLeft > level && left <= level }
        // Lowest level first.
        var levels: [(kind: NoticeMemory.Kind, notice: PlanNotice)] = []
        if settings.ranOut && crossed(0) {
            levels.append((.ranOut, .ranOut(limit: limit.title)))
        }
        if settings.critical && crossed(settings.criticalLevel) {
            levels.append((.critical, .critical(limit: limit.title, left: max(0, left))))
        }
        if settings.warning && crossed(settings.warningLevel) {
            levels.append((.warning, .warning(limit: limit.title, left: max(0, left))))
        }
        if let lowest = levels.first, !memory.hasPopped(lowest.kind, limit) {
            notices.append(lowest.notice)
        }
        for level in levels {
            memory.record(level.kind, limit)
        }
        return notices
    }

    /// Pops when a limit becomes burning fast. It pops again only after its projection falls
    /// back to 90% and it burns fast once more, and at most once per window.
    private static func burningFast(_ limit: PlanLimit, now: Date, memory: inout NoticeMemory) -> PlanNotice? {
        guard let pace = Pace(limit: limit, now: now) else { return nil }
        if let projected = pace.projected, projected <= burningRearm {
            memory.burning.remove(limit.id)
            return nil
        }
        guard let runsOutAt = pace.runsOutAt, !memory.burning.contains(limit.id), !memory.hasPopped(.burningFast, limit) else { return nil }
        memory.burning.insert(limit.id)
        memory.record(.burningFast, limit)
        return .burningFast(limit: limit.title, runsOutAt: runsOutAt)
    }

    /// True when the reset is under 24 hours away, more than half is left, and the window is
    /// longer than a day. Money caps never count, in any currency.
    static func isUseItOrLoseIt(_ limit: PlanLimit, now: Date = .now) -> Bool {
        guard !limit.unit.isMoney, let percent = limit.percent, let resetsAt = limit.resetsAt, let window = limit.window else { return false }
        let untilReset = resetsAt.timeIntervalSince(now)
        return window > loseItWithin && untilReset > 0 && untilReset < loseItWithin && 100 - percent > loseItLeft
    }
}

// The words use the page's formatters, so they live on the main actor.
extension PlanNotice {
    func pop(tool: String, now: Date = .now) -> Pop {
        switch self {
        case .warning(let limit, let left):
            Pop(source: "aiusage", symbol: "gauge.with.needle", title: "\(tool) \(limit)", detail: "\(Int(left.rounded()))% left", duration: .seconds(8))
        case .critical(let limit, let left):
            Pop(source: "aiusage", symbol: "exclamationmark.triangle.fill", title: "\(tool) \(limit)", detail: "Only \(Int(left.rounded()))% left", duration: .seconds(8))
        case .burningFast(let limit, let runsOutAt):
            Pop(source: "aiusage", symbol: "flame", title: "\(tool) \(limit)", detail: "Burning fast: out in \(UsageFormat.countdown(to: runsOutAt, now: now))", duration: .seconds(8))
        case .useItOrLoseIt(let limit, let left, let resetsAt):
            Pop(source: "aiusage", symbol: "hourglass", title: "\(tool) \(limit)", detail: "\(Int(left.rounded()))% left, resets in \(UsageFormat.countdown(to: resetsAt, now: now))", duration: .seconds(8))
        case .ranOut(let limit):
            Pop(source: "aiusage", symbol: "gauge.with.needle.fill", title: "\(tool) \(limit)", detail: "Limit reached", duration: .seconds(8))
        case .back(let limit):
            Pop(source: "aiusage", symbol: "arrow.counterclockwise", title: "\(tool) \(limit)", detail: "Back after its reset", duration: .seconds(6))
        case .lowBalance(let amount):
            Pop(source: "aiusage", symbol: "dollarsign.circle", title: "\(tool) balance", detail: "\(PlanBalance.dollars(amount)) left", duration: .seconds(8), detailIsPrivate: isPrivate)
        }
    }
}
