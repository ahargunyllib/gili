import Foundation

/// How I arranged the AI page: hidden cards and limits, the card order, the limit order in
/// each card, and card names. Everything is keyed by the stable card id and `LimitID`, so it
/// survives a relaunch. A card's id is the card of its limits (`LimitID.card`), like `claude`,
/// `codex`, or `claude@1e91dd84` for a second account.
///
/// The page, the notices and later the priority groups and the island ask it what shows.
/// Nothing is ever sorted on its own: saved ids keep their order, and ids it doesn't know
/// yet, like a new card or limit, go at the bottom in the order the source gives them.
nonisolated struct UsageLayout: Codable, Equatable, Sendable {
    var hiddenCards: Set<String> = []
    var hiddenLimits: Set<LimitID> = []
    var cardOrder: [String] = []
    /// Each card's limit order, by card id.
    var limitOrder: [String: [LimitID]] = [:]
    /// The names I gave cards, by card id.
    var names: [String: String] = [:]

    // MARK: Asking

    func showsCard(_ card: String) -> Bool {
        !hiddenCards.contains(card)
    }

    /// True when a limit or balance shows: neither it nor its card is hidden.
    /// Hidden limits leave the page, the notices, the priority groups and the island.
    func isVisible(_ id: LimitID) -> Bool {
        showsCard(id.card) && !hiddenLimits.contains(id)
    }

    /// The name I gave a card, or its own name.
    func name(of card: String, default fallback: String) -> String {
        names[card] ?? fallback
    }

    /// Every card, hidden or not, in my order.
    func orderedCards(_ cards: [String]) -> [String] {
        Self.ordered(cards, by: cardOrder)
    }

    /// The cards that show, in my order.
    func shownCards(_ cards: [String]) -> [String] {
        orderedCards(cards).filter(showsCard)
    }

    /// Every limit of a card, hidden or not, in my order.
    func orderedLimits(_ limits: [PlanLimit], card: String) -> [PlanLimit] {
        let order = Self.ordered(limits.map(\.id), by: limitOrder[card] ?? [])
        let byID = Dictionary(limits.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return order.compactMap { byID[$0] }
    }

    /// A card's reading as the page shows it: hidden limits and balances gone, limits in my order.
    func apply(to usage: PlanUsage, card: String) -> PlanUsage {
        var shown = usage
        shown.limits = orderedLimits(usage.limits, card: card).filter { isVisible($0.id) }
        shown.balances = usage.balances.filter { isVisible($0.id) }
        return shown
    }

    // MARK: Changing

    /// Gives a new card the place of another, like a merged card the place of the first
    /// account's card, unless it has a place already.
    mutating func place(_ card: String, at other: String) {
        guard !cardOrder.contains(card), let index = cardOrder.firstIndex(of: other) else { return }
        cardOrder.insert(card, at: index)
    }

    mutating func setShowsCard(_ shows: Bool, _ card: String) {
        if shows { hiddenCards.remove(card) } else { hiddenCards.insert(card) }
    }

    mutating func setShowsLimit(_ shows: Bool, _ id: LimitID) {
        if shows { hiddenLimits.remove(id) } else { hiddenLimits.insert(id) }
    }

    /// Renames a card. An empty name, or its own name, takes the name away.
    mutating func rename(_ card: String, to name: String, default fallback: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        names[card] = name.isEmpty || name == fallback ? nil : name
    }

    /// Moves cards in the full list, hidden ones included, as a SwiftUI `List` reorder does.
    mutating func moveCards(_ cards: [String], fromOffsets source: IndexSet, toOffset destination: Int) {
        var all = orderedCards(cards)
        all.move(fromOffsets: source, toOffset: destination)
        cardOrder = Self.saved(all, keeping: cardOrder)
    }

    /// Moves a shown card one place left (-1) or right (+1) among the shown cards.
    /// Hidden cards keep their place.
    mutating func moveCard(_ card: String, by offset: Int, in cards: [String]) {
        let hidden = hiddenCards
        let moved = Self.stepped(card, by: offset, in: orderedCards(cards)) { !hidden.contains($0) }
        cardOrder = Self.saved(moved, keeping: cardOrder)
    }

    /// Moves a card's limits in the full list, hidden ones included, as a `List` reorder does.
    mutating func moveLimits(_ limits: [LimitID], card: String, fromOffsets source: IndexSet, toOffset destination: Int) {
        var all = Self.ordered(limits, by: limitOrder[card] ?? [])
        all.move(fromOffsets: source, toOffset: destination)
        limitOrder[card] = Self.saved(all, keeping: limitOrder[card] ?? [])
    }

    /// Moves a shown limit one place up (-1) or down (+1) among its card's shown limits.
    mutating func moveLimit(_ id: LimitID, by offset: Int, in limits: [LimitID]) {
        let card = id.card
        let layout = self
        let moved = Self.stepped(id, by: offset, in: Self.ordered(limits, by: limitOrder[card] ?? []), shown: layout.isVisible)
        limitOrder[card] = Self.saved(moved, keeping: limitOrder[card] ?? [])
    }

    // MARK: Ordering

    /// Saved ids first, in their saved order. Ids the saved order doesn't know follow in the
    /// order given. Saved ids that aren't given are left out.
    static func ordered<ID: Hashable>(_ ids: [ID], by saved: [ID]) -> [ID] {
        let rank = Dictionary(saved.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let known = ids.filter { rank[$0] != nil }.sorted { rank[$0]! < rank[$1]! }
        return known + ids.filter { rank[$0] == nil }
    }

    /// The order to save: the new full order, then saved ids missing from it, like a tool
    /// that isn't set up right now, so they keep a place for when they come back.
    private static func saved<ID: Hashable>(_ order: [ID], keeping old: [ID]) -> [ID] {
        let present = Set(order)
        return order + old.filter { !present.contains($0) }
    }

    /// Swaps an id with its shown neighbor. The ids that don't show keep their slots.
    private static func stepped<ID: Hashable>(_ id: ID, by offset: Int, in all: [ID], shown: (ID) -> Bool) -> [ID] {
        var visible = all.filter(shown)
        guard let from = visible.firstIndex(of: id) else { return all }
        let to = from + offset
        guard visible.indices.contains(to) else { return all }
        visible.swapAt(from, to)
        // Refill the shown slots with the new shown order.
        var next = visible.makeIterator()
        return all.map { shown($0) ? next.next() ?? $0 : $0 }
    }
}

// MARK: Page columns

/// One column of the AI page: a main card with small cards in a row under it, or only
/// small cards. The Anthropic card is small.
nonisolated struct UsageColumn: Hashable, Sendable {
    var main: String?
    var small: [String] = []

    /// At most two small cards share a row.
    static let smallPerRow = 2

    /// Lays the shown cards out in order. A small card joins the row under the limit card
    /// before it, so the default order keeps Anthropic under OpenRouter.
    /// T3 Code is too full to share its column. Other small cards get a column of their own.
    static func columns(_ cards: [String], small: Set<String>, sharesColumn: (String) -> Bool) -> [UsageColumn] {
        var columns: [UsageColumn] = []
        for card in cards {
            guard small.contains(card) else {
                columns.append(UsageColumn(main: card))
                continue
            }
            if var last = columns.last, last.small.count < smallPerRow, last.main.map(sharesColumn) ?? true {
                last.small.append(card)
                columns[columns.count - 1] = last
            } else {
                columns.append(UsageColumn(main: nil, small: [card]))
            }
        }
        return columns
    }
}
