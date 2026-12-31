import SwiftUI

/// The limits I pinned to the island (right-click → Show on Island): at most two, oldest
/// first, keyed by `LimitID` so they survive a relaunch. They show in the AI limits idle look,
/// and they peek while one is Running out.
///
/// A hidden limit can't be pinned, and a pinned one drops off the island while it's hidden.
/// Pinning a third replaces the oldest.
nonisolated struct IslandPins: Codable, Equatable, Sendable {
    /// Oldest first.
    private(set) var ids: [LimitID] = []

    /// One on each side of the notch.
    static let most = 2

    init(_ ids: [LimitID] = []) {
        self.ids = Array(ids.suffix(Self.most))
    }

    func contains(_ id: LimitID) -> Bool { ids.contains(id) }

    /// True when a limit can be pinned: it shows on the page.
    static func canPin(_ id: LimitID, layout: UsageLayout) -> Bool {
        layout.isVisible(id)
    }

    /// The pin a new one would replace: the oldest, once both places are taken.
    func replaced(by id: LimitID, layout: UsageLayout) -> LimitID? {
        let kept = shown(in: layout).filter { $0 != id }
        return kept.count >= Self.most ? kept.first : nil
    }

    /// Pins a limit, unless it's hidden. Hidden pins go first, then the oldest makes room.
    mutating func pin(_ id: LimitID, layout: UsageLayout) {
        guard Self.canPin(id, layout: layout), !contains(id) else { return }
        ids = Array((shown(in: layout) + [id]).suffix(Self.most))
    }

    mutating func unpin(_ id: LimitID) {
        ids.removeAll { $0 == id }
    }

    /// The pins that show on the island: hidden ones drop off.
    func shown(in layout: UsageLayout) -> [LimitID] {
        ids.filter(layout.isVisible)
    }

    /// True when the plan cards have to be read while the island is closed. Claude, OpenRouter
    /// and Anthropic always poll, so only a tool card pin needs the notices' 10-minute reads.
    func needsBackgroundReads(layout: UsageLayout) -> Bool {
        shown(in: layout).contains { !Self.alwaysRead.contains($0.provider) }
    }

    /// The cards the service reads on their own poll, page open or not.
    static let alwaysRead: Set<String> = [ClaudeLimits.provider, "openrouter", "anthropic"]

    /// Each shown pin with its latest reading, in pin order. A pin whose card has no reading
    /// yet, or whose limit is gone, leaves no gap.
    static func limits(
        _ pins: [LimitID],
        reading: (String) -> PlanUsage?,
        warningLevel: Double,
        now: Date = .now
    ) -> [PinnedLimit] {
        pins.compactMap { id in
            guard let limit = reading(id.card)?.limits.first(where: { $0.id == id }) else { return nil }
            let group = PriorityBoard.group(of: limit, warningLevel: warningLevel, now: now)
            return PinnedLimit(limit: limit, isRunningOut: group == .runningOut)
        }
    }

    /// The pinned limits peek only while one of them is Running out.
    static func peeks(_ limits: [PinnedLimit]) -> Bool {
        limits.contains(where: \.isRunningOut)
    }
}

/// One pinned limit as the island shows it.
nonisolated struct PinnedLimit: Equatable, Sendable {
    var limit: PlanLimit
    /// In the priority board's Running out group: the amount turns orange.
    var isRunningOut: Bool

    var id: LimitID { limit.id }
}

// MARK: Tool icons

/// A plain SF Symbol for each tool, so the island tells two pins apart. No brand art.
nonisolated enum ToolGlyph {
    static func symbol(for provider: String) -> String {
        switch provider {
        case ClaudeLimits.provider: "sparkle"
        case "codex": "terminal"
        case "antigravity": "arrow.up.circle"
        case "openrouter": "arrow.triangle.branch"
        case "anthropic": "dollarsign.circle"
        case "ollama": "cpu"
        case "vercel": "network"
        case "capy": "pawprint"
        case "nexus": "bolt"
        case "copilot-org": "person.2"
        case "zai": "z.circle"
        case "minimax": "m.circle"
        default: "gauge.with.needle"
        }
    }
}

// MARK: Island views

/// What the island shows for the pins: the first beside the notch on the left, the second on
/// the right. Black, white text and the SF fonts, like the other idle looks.
enum IslandLimitsView {
    /// Nil with nothing pinned, so the island stays the plain notch.
    @MainActor
    static func content(_ limits: [PinnedLimit], amount: AmountShown, blurs: Bool) -> PeekContent? {
        guard let first = limits.first else { return nil }
        let second = limits.dropFirst().first
        return PeekContent {
            PinnedLimitLabel(pinned: first, amount: amount)
                .environment(\.blursPrivate, blurs)
        } trailing: {
            if let second {
                PinnedLimitLabel(pinned: second, amount: amount)
                    .environment(\.blursPrivate, blurs)
            }
        }
    }
}

/// A tool icon and the amount, like "✳︎ 42%". Money blurs while privacy mode hides it.
private struct PinnedLimitLabel: View {
    let pinned: PinnedLimit
    let amount: AmountShown

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: ToolGlyph.symbol(for: pinned.limit.id.provider))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(pinned.limit.shortAmountText(amount))
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(pinned.isRunningOut ? Color.orange : Color.white)
                .privateValue(pinned.limit.isPrivate)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(pinned.limit.title): \(pinned.limit.amountText(amount))")
    }
}

// MARK: Menu

/// Right-click on a limit: Show on Island, or Remove from Island. With both places taken,
/// the button names the pin it replaces.
struct IslandPinButton: View {
    let limit: PlanLimit
    let service: AIUsageService

    var body: some View {
        if service.isPinned(limit.id) {
            Button("Remove from Island") { service.unpin(limit.id) }
        } else if let replaced = service.pinReplaced(by: limit.id) {
            Button("Show on Island Instead of \(replaced)") { service.pin(limit.id) }
        } else {
            Button("Show on Island") { service.pin(limit.id) }
                .disabled(!service.canPin(limit.id))
        }
    }
}
