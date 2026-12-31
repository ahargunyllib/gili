import SwiftUI

/// The AI tab: the priority groups first, then a column per card, in my order. T3 Code is
/// the wide one, and the small Anthropic card sits under the limit card before it, unless
/// that card is too full to share its column. With priority groups or tool cards, the row
/// scrolls sideways.
/// Right-click a card or a limit to move, rename or hide it.
///
/// The priority groups are a leading column, not a strip on top: the island is short, and
/// the cards already fill its height. Reading left to right, the column is the first thing
/// seen, and scrolling sideways reaches the cards it sums up.
struct AIUsagePage: View {
    let service: AIUsageService
    /// The card whose name is being edited.
    @State private var renaming: String?
    /// The history row whose details show in place of the cards.
    @State private var details: HistoryDetailsTarget?
    /// Each card's size on the page, so its picture has the same size.
    @State private var cardSizes: [String: CGSize] = [:]
    /// What was just copied as a picture, a card's id or `priorityID`, while "Copied" shows.
    @State private var copied: String?

    private typealias Card = AIUsageService.Card

    var body: some View {
        let columns = UsageColumn.columns(service.shownCards, small: Card.small, sharesColumn: Card.sharesColumn)
        // The board's groups only change with the readings, so it can be built once here;
        // the column builds it again every minute for the pace.
        let showsPriority = !service.priority().isEmpty
        Group {
            if let details {
                HistoryDetailsView(
                    name: service.name(of: details.card),
                    label: details.label,
                    row: service.historyRow(of: details.card, details.period),
                    note: service.historyNote(of: details.card)
                ) { self.details = nil }
            } else if service.shownPlans.isEmpty && !showsPriority {
                row(columns, flexible: true)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        if showsPriority {
                            TimelineView(.everyMinute) { context in
                                PriorityColumn(
                                    board: service.priority(now: context.date),
                                    now: context.date,
                                    copied: copied == Self.priorityID,
                                    copy: copyPriority
                                )
                            }
                        }
                        row(columns, flexible: false)
                    }
                    .frame(maxHeight: .infinity)
                }
                .scrollIndicators(.never)
            }
        }
        .environment(service.display)
        .environment(service)
        .environment(\.blursPrivate, service.blursPrivate)
        .environment(\.renamingCard, $renaming)
        .environment(\.historyDetails, $details)
        .onAppear { service.refreshT3() }
        .task { await service.readPlansWhileOpen() }
    }

    /// Without tool cards, T3 Code takes the room that's left.
    private func row(_ columns: [UsageColumn], flexible: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(columns, id: \.self) { column in
                let width = width(of: column, flexible: flexible)
                VStack(spacing: 10) {
                    if let main = column.main {
                        card(main)
                    }
                    if !column.small.isEmpty {
                        HStack(spacing: 10) {
                            ForEach(column.small, id: \.self) { card($0) }
                        }
                        .frame(height: 84)
                    }
                    if column.main == nil {
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: width ?? .infinity, maxHeight: .infinity)
                .frame(width: width)
            }
        }
        .frame(maxWidth: flexible ? .infinity : nil, maxHeight: .infinity, alignment: .leading)
    }

    private func width(of column: UsageColumn, flexible: Bool) -> CGFloat? {
        switch column.main {
        case Card.t3: flexible ? nil : 330
        case nil: 236
        case let card? where LimitID.parts(ofCard: card).provider == Card.claude: 236
        // A card with history rows needs room for its figures side by side: three for a
        // tool, five for OpenRouter.
        case let card? where (service.reading(of: card)?.history.count ?? 0) > 3: 380
        case let card? where service.reading(of: card)?.history.isEmpty == false: 236
        default: 200
        }
    }

    @ViewBuilder private func card(_ id: String) -> some View {
        let name = service.name(of: id)
        cardFace(id, forPicture: false)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { cardSizes[id] = $0 }
            .overlay(alignment: .top) {
                if copied == id {
                    CopiedBadge().padding(.top, 6)
                }
            }
            .contextMenu {
                let shown = service.shownCards
                let provider = LimitID.parts(ofCard: id).provider
                Button("Rename…") { renaming = id }
                Button("Move Left") { service.moveCard(id, by: -1) }
                    .disabled(shown.first == id)
                Button("Move Right") { service.moveCard(id, by: 1) }
                    .disabled(shown.last == id)
                if service.canMerge(provider) && service.accountCards(provider).count > 1 {
                    Divider()
                    Toggle("Merge Accounts", isOn: Binding(
                        get: { service.isMerging(provider) },
                        set: { service.setMerged($0, provider: provider) }
                    ))
                }
                Divider()
                Button("Copy as Picture") { copyCard(id) }
                    .disabled(!service.hasValue(id))
                Divider()
                Button("Hide \(name)") { service.setShowsCard(false, id) }
            }
    }

    /// A card itself. For a picture it leaves names out, as `label(of:forPicture:)` says,
    /// and has no notes, which can name an account, and no buttons.
    @ViewBuilder private func cardFace(_ id: String, forPicture: Bool) -> some View {
        let label = service.label(of: id, forPicture: forPicture)
        let name = label.name
        switch id {
        case Card.t3:
            T3Card(card: id, title: name, state: service.t3)
        case Card.openRouter:
            PlanCard(
                card: id,
                name: name,
                state: service.shown(service.openRouter, card: id),
                note: forPicture ? nil : service.openRouterNote,
                fix: nil,
                historyNote: AIUsageService.openRouterHistoryNote,
                refresh: AIUsageService.keyedInterval
            )
        case Card.anthropic:
            // Spend has no cap, so it shows as spend, never used or left.
            BalanceCard(card: id, title: name, state: service.shown(service.anthropic, card: id), note: forPicture ? nil : service.anthropicNote,
                        figure: { usage in
                            usage.history(.thisMonth)?.cost.map { .spend($0, label: Date.now.formatted(.dateTime.month(.abbreviated))) }
                        })
        default:
            let provider = LimitID.parts(ofCard: id).provider
            if provider == Card.claude {
                ClaudeCard(card: id, name: name, account: label.account,
                           state: service.shown(service.state(of: id), card: id), note: forPicture ? nil : service.note(of: id))
            } else if AIUsageService.isMergedCard(id) || service.setUpPlans.contains(where: { $0.id == id }) {
                PlanCard(
                    card: id,
                    name: name,
                    account: label.account,
                    state: service.shown(service.state(of: id), card: id),
                    note: forPicture ? nil : service.note(of: id),
                    fix: forPicture ? nil : fix(for: id),
                    historyNote: service.historyNote(of: id)
                )
            }
        }
    }

    // MARK: Copy as picture

    /// A card as a picture, at `size`, with names left out. Render mode draws one too.
    func cardPicture(_ id: String, size: CGSize, now: Date = .now) -> Data? {
        UsagePicture.png(cardFace(id, forPicture: true), size: size, display: service.display, blurs: service.blursPrivate, now: now)
    }

    /// The priority column as a picture, with names left out and the groups in `unfolded` open.
    func priorityPicture(unfolded: Set<PriorityBoard.Group> = [], now: Date = .now) -> Data? {
        let column = PriorityColumn(board: service.priority(now: now, forPicture: true), now: now, unfolded: unfolded)
        return UsagePicture.png(column, size: nil, display: service.display, blurs: service.blursPrivate, now: now)
    }

    /// Copies a card as a picture, at its size on the page.
    private func copyCard(_ id: String) {
        guard let size = cardSizes[id] else { return }
        copy(cardPicture(id, size: size), shown: id)
    }

    private func copyPriority(unfolded: Set<PriorityBoard.Group>) {
        copy(priorityPicture(unfolded: unfolded), shown: Self.priorityID)
    }

    /// Puts the picture on the pasteboard, and shows "Copied" for a moment.
    private func copy(_ png: Data?, shown: String) {
        guard let png, UsagePicture.copy(png) else { return }
        withAnimation(.easeOut(duration: 0.15)) { copied = shown }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard copied == shown else { return }
            withAnimation(.easeOut(duration: 0.3)) { copied = nil }
        }
    }

    /// The id `copied` holds after the priority column is copied.
    private static let priorityID = "priority"
}

extension AIUsagePage {
    /// The button on a tool card that can't read: **Sign in** runs the account's own login, and
    /// **Type key** opens Settings when the service refused a typed key. A merged card fixes
    /// the first account that needs it.
    private func fix(for card: String) -> PlanCard.Fix? {
        let accounts = AIUsageService.isMergedCard(card) ? service.accountCards(LimitID.parts(ofCard: card).provider) : [card]
        if let account = accounts.first(where: service.needsSignIn.contains), let signIn = service.signIn(of: account) {
            return PlanCard.Fix(title: "Sign in") { SignInRunner.run(signIn) }
        }
        if accounts.contains(where: { service.problems[$0] == .keyRefused }) {
            return PlanCard.Fix(title: "Type key") { service.perform(.typeKey) }
        }
        return nil
    }
}

extension EnvironmentValues {
    /// The card whose name is being edited on the AI page, if any.
    @Entry var renamingCard: Binding<String?> = .constant(nil)
}

/// Right-click on a limit: move it in its card, pin it to the island, or hide it.
private struct LimitMenu: View {
    let limit: PlanLimit
    @Environment(AIUsageService.self) private var service: AIUsageService?

    var body: some View {
        if let service {
            let card = limit.id.card
            let shown = service.shownLimits(of: card).map(\.id)
            Button("Move Up") { service.moveLimit(limit.id, by: -1) }
                .disabled(shown.first == limit.id)
            Button("Move Down") { service.moveLimit(limit.id, by: 1) }
                .disabled(shown.last == limit.id)
            Divider()
            IslandPinButton(limit: limit, service: service)
            Divider()
            Button("Hide \(limit.title)") { service.setShowsLimit(false, limit.id) }
        }
    }
}

/// The card's name as a field, after Rename…. Return saves, Escape or clicking away cancels.
/// An empty name goes back to the card's own name.
private struct RenameField: View {
    let card: String
    let service: AIUsageService
    let done: () -> Void

    @State private var text = ""
    @State private var wasFocused = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField(service.defaultName(of: card), text: $text)
            .textFieldStyle(.plain)
            .font(.callout.weight(.semibold))
            .focused($focused)
            .onSubmit {
                service.rename(card, to: text)
                done()
            }
            .onExitCommand(perform: done)
            .padding(.horizontal, 4)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
            .onAppear {
                text = service.name(of: card)
                service.takeKeyboard()
                focused = true
            }
            .onChange(of: focused) { _, isFocused in
                if isFocused {
                    wasFocused = true
                } else if wasFocused {
                    done()
                }
            }
    }
}

// MARK: Coding tool plans

/// One coding tool's plan, or OpenRouter: its first two limits as bars with their resets, the
/// rest as short lines, then credits or balance left, and history rows to click for details.
struct PlanCard: View {
    let card: String
    /// The tool's name, or the one I gave the card.
    let name: String
    /// Who the account is, like an email, when the tool has more than one.
    var account: String?
    let state: UsageCardState<PlanUsage>
    let note: String?
    /// Set when the card needs me: a sign-in, or a key to type again.
    let fix: Fix?
    var historyNote: String?
    /// How often the card reads, for the stale clock.
    var refresh: TimeInterval = AIUsageService.pageInterval

    /// A card's button, like **Sign in** or **Type key**.
    struct Fix {
        var title: String
        var action: () -> Void
    }

    private var fullTitle: String {
        guard let plan = state.value?.plan else { return name }
        return "\(name) \(plan)"
    }

    var body: some View {
        UsageCard(card: card, title: fullTitle, subtitle: account, state: state, updated: \.fetchedAt, refresh: refresh) { usage in
            // When everything doesn't fit, each reset moves beside its bar, as on the Claude card.
            ViewThatFits(in: .vertical) {
                content(usage, compact: false)
                content(usage, compact: true)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let fix {
                Button(fix.title, action: fix.action)
                    .controlSize(.small)
                    .padding(10)
            }
        }
    }

    private func content(_ usage: PlanUsage, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            ForEach(usage.limits.prefix(2)) { limit in
                LimitRow(limit: limit, compact: compact)
            }
            // The rest, like Spark's windows and the credit limit, one short line each.
            // Hover for resets and caps.
            ForEach(usage.limits.dropFirst(2)) { limit in
                ModelLimit(limit: limit, wide: true)
            }
            if usage.limits.isEmpty && usage.balances.isEmpty && usage.history.isEmpty {
                Text("No limits to show")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // Credits and banked resets share a line when they fit.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    ForEach(usage.balances) { BalanceLine(balance: $0) }
                }
                VStack(alignment: .leading, spacing: compact ? 5 : 7) {
                    ForEach(usage.balances) { BalanceLine(balance: $0) }
                }
            }
            if !usage.history.isEmpty {
                HistoryStrip(card: card, rows: usage.history, note: historyNote)
            }
            if let note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
        }
    }
}

// MARK: Card chrome

/// The frame every source card shares: a title, a "last updated" time, and the content.
/// With a refresh interval, a clock marks a last good read older than two refreshes.
struct UsageCard<Value: Equatable, Content: View>: View {
    /// The card's id, for Rename…. Nil for a card that can't be renamed.
    var card: String?
    let title: String
    /// A line under the title, like the account's email.
    var subtitle: String?
    let state: UsageCardState<Value>
    var updated: (Value) -> Date?
    var showsUpdated = true
    var refresh: TimeInterval?
    @ViewBuilder var content: (Value) -> Content

    @Environment(\.renamingCard) private var renaming
    @Environment(AIUsageService.self) private var service: AIUsageService?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                if let card, let service, renaming.wrappedValue == card {
                    RenameField(card: card, service: service) { renaming.wrappedValue = nil }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(.callout.weight(.semibold))
                        if let subtitle {
                            Text(subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .privateValue()
                        }
                    }
                }
                Spacer(minLength: 4)
                if let value = state.value, let date = updated(value) {
                    if let refresh {
                        StaleClock(readAt: date, refresh: refresh)
                    }
                    if showsUpdated {
                        Text(date, format: .relative(presentation: .named))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            switch state {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let value):
                content(value)
            case .unavailable(let message):
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: T3 Code

private struct T3Card: View {
    let card: String
    let title: String
    let state: UsageCardState<T3UsageReport>

    private func target(_ period: UsageHistoryRow.Period, _ label: String) -> HistoryDetailsTarget {
        HistoryDetailsTarget(card: card, period: period, label: label)
    }

    var body: some View {
        UsageCard(card: card, title: title, state: state, updated: \.readAt) { report in
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    Figure(label: "Today", value: UsageFormat.usd(report.todayUsd), details: target(.today, "Today"))
                    Figure(label: "This week", value: UsageFormat.usd(report.weekUsd), details: target(.thisWeek, "This week"))
                    Figure(label: report.monthLabel, value: UsageFormat.usd(report.monthUsd), details: target(.thisMonth, report.monthLabel))
                }
                Text("\(UsageFormat.tokens(report.todayTokens)) tokens today · \(UsageFormat.tokens(report.monthTokens)) \(report.monthLabel.lowercased())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Sparkline(days: report.days)
                    .frame(height: 34)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(report.models.prefix(3)) { row in
                        HStack {
                            Text(row.model)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(UsageFormat.tokens(row.tokens))
                                .foregroundStyle(.secondary)
                            Text(UsageFormat.usd(row.costUsd))
                                .frame(minWidth: 64, alignment: .trailing)
                                .privateValue()
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
            }
        }
    }
}

/// A big dollar figure with its label. Click it to see its history row's details.
private struct Figure: View {
    let label: String
    let value: String
    var details: HistoryDetailsTarget?
    @Environment(\.historyDetails) private var shown

    var body: some View {
        Button {
            shown.wrappedValue = details
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .privateValue()
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(details == nil)
        .help(details == nil ? "" : "Click for the models behind \(label.lowercased()).")
    }
}

/// One bar per day, scaled to the most expensive day.
private struct Sparkline: View {
    let days: [T3UsageReport.Day]

    var body: some View {
        let peak = max(days.map(\.costUsd).max() ?? 0, 0.01)
        GeometryReader { proxy in
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(days, id: \.date) { day in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(day.date == days.last?.date ? Color.orange : Color.white.opacity(0.35))
                        .frame(height: max(2, proxy.size.height * day.costUsd / peak))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

// MARK: Claude plan limits

struct ClaudeCard: View {
    let card: String
    /// "Claude", or the name I gave the card.
    let name: String
    /// Who the account is, like an email, when there is more than one.
    var account: String?
    let state: UsageCardState<PlanUsage>
    let note: String?

    private var title: String {
        guard let plan = state.value?.plan else { return name }
        return "\(name) \(plan)"
    }

    var body: some View {
        UsageCard(card: card, title: title, subtitle: account, state: state, updated: \.fetchedAt, refresh: ClaudeLimitsPolicy.interval) { usage in
            // The card shares its column with the small cards, so it is short. When the
            // per-model line doesn't fit under the rows, each reset moves beside its bar.
            ViewThatFits(in: .vertical) {
                limits(usage, compact: false)
                limits(usage, compact: true)
            }
        }
    }

    private func limits(_ usage: PlanUsage, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            ForEach(usage.limits.prefix(2)) { limit in
                LimitRow(limit: limit, compact: compact)
            }
            // The rest, like the per-model weekly windows and extra usage, on one line to
            // fit the card. Hover for resets and caps.
            let models = usage.limits.dropFirst(2)
            if !models.isEmpty {
                HStack(spacing: 10) {
                    ForEach(models) { limit in
                        ModelLimit(limit: limit)
                    }
                }
            }
            if let note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
        }
    }
}

/// The color for how much of a window is used.
func limitTint(_ percent: Double) -> Color {
    switch percent {
    case 95...: .red
    case 80...: .orange
    default: .green
    }
}

/// One per-model weekly window, like "● Opus 66%". Click to switch used or left.
/// Wide, it fills its line with the amount at the end, for a list of short lines.
private struct ModelLimit: View {
    let limit: PlanLimit
    var wide = false
    @Environment(UsageDisplay.self) private var display
    @Environment(\.blursPrivate) private var blurs

    /// The hover text: the full amount, the reset, and what a click does. While money blurs,
    /// it leaves out the amounts.
    private var help: String {
        let reset = limit.resetsAt.map { " " + UsageFormat.resetLine($0, shown: display.reset) + "." } ?? ""
        let pace = Pace(limit: limit)?.projectionText().map { " \($0)." } ?? ""
        if blurs && limit.isPrivate { return "\(limit.title).\(reset)\(pace)" }
        let shares = limit.sharesText(display.amount).map { "\n\($0)" } ?? ""
        return "\(limit.title): \(limit.amountText(display.amount)).\(reset)\(pace) \(amountHelp(display)).\(shares)"
    }

    var body: some View {
        SwitchButton(help: help) {
            display.toggleAmount()
        } label: {
            HStack(spacing: 4) {
                Circle()
                    .fill(limitTint(limit.percent ?? 0))
                    .frame(width: 6, height: 6)
                Text(limit.shortTitle)
                    .foregroundStyle(.secondary)
                if wide {
                    Spacer(minLength: 4)
                }
                Text(wide ? limit.amountText(display.amount) : limit.shortAmountText(display.amount))
                    .monospacedDigit()
                    .fontWeight(.semibold)
                    .privateValue(limit.isPrivate)
            }
            .font(.caption2)
        }
        .contextMenu { LimitMenu(limit: limit) }
    }
}

private struct LimitRow: View {
    let limit: PlanLimit
    /// Puts the reset beside the bar instead of under it, for a short card.
    var compact = false
    @Environment(UsageDisplay.self) private var display
    @Environment(\.blursPrivate) private var blurs

    /// Each account's amount on a merged limit, left out while money blurs.
    private var shares: String? {
        blurs && limit.isPrivate ? nil : limit.sharesText(display.amount)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(limit.title)
                    .help(shares ?? "")
                Spacer()
                SwitchButton(help: [shares, amountHelp(display)].compactMap(\.self).joined(separator: "\n")) {
                    display.toggleAmount()
                } label: {
                    Text(limit.amountText(display.amount))
                        .monospacedDigit()
                        .fontWeight(.semibold)
                        .privateValue(limit.isPrivate)
                }
            }
            .font(.caption)
            if compact {
                HStack(spacing: 8) {
                    bar
                    // A shared width keeps the bars even; a longer reset still fits.
                    if let resetsAt = limit.resetsAt {
                        ResetText(date: resetsAt)
                            .fixedSize()
                            .frame(minWidth: 92, alignment: .trailing)
                    }
                }
            } else {
                bar
                if let resetsAt = limit.resetsAt {
                    ResetText(date: resetsAt)
                }
            }
        }
        .contentShape(Rectangle())
        .contextMenu { LimitMenu(limit: limit) }
    }

    /// A limit with no cap has nothing to fill, so it shows no bar.
    /// The bar fills what the amount shows; its color always follows what is used.
    @ViewBuilder private var bar: some View {
        if let percent = limit.percent, let fill = limit.barPercent(display.amount) {
            // The tick and the projection move with the clock.
            TimelineView(.everyMinute) { context in
                let pace = Pace(limit: limit, now: context.date)
                GeometryReader { proxy in
                    Capsule()
                        .fill(.white.opacity(0.15))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(limitTint(percent))
                                .frame(width: max(4, proxy.size.width * fill / 100))
                        }
                        .overlay(alignment: .leading) {
                            if let pace {
                                PaceTick(percent: pace.tick(display.amount), width: proxy.size.width)
                            }
                        }
                }
                .frame(height: 5)
                .contentShape(Rectangle())
                .help(pace?.help(display.amount, now: context.date) ?? "")
            }
        }
    }
}

/// The pace tick: a thin mark where the bar would be now at an even pace through the window.
private struct PaceTick: View {
    let percent: Double
    let width: CGFloat

    var body: some View {
        Capsule()
            .fill(.white.opacity(0.85))
            .frame(width: 1.5, height: 9)
            .offset(x: min(max(width * percent / 100 - 0.75, 0), width - 1.5))
    }
}

/// A limit's reset, as a countdown or the exact time. Click to switch every card.
private struct ResetText: View {
    let date: Date
    @Environment(UsageDisplay.self) private var display

    var body: some View {
        TimelineView(.everyMinute) { context in
            SwitchButton(help: display.reset == .countdown ? "Click to show the exact time, on every card" : "Click to show a countdown, on every card") {
                display.toggleReset()
            } label: {
                Text(UsageFormat.resetLine(date, shown: display.reset, now: context.date))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A balance on a tool card, like "12.5 credits left". It switches only when it knows its total.
private struct BalanceLine: View {
    let balance: PlanBalance
    @Environment(UsageDisplay.self) private var display

    var body: some View {
        let text = Text((balance.title.map { "\($0): " } ?? "") + balance.amountText(display.amount))
            .font(.caption.monospacedDigit())
            .privateValue(balance.isPrivate)
        if balance.total != nil {
            SwitchButton(help: amountHelp(display)) { display.toggleAmount() } label: { text }
        } else {
            text
        }
    }
}

/// Shows a clock while the last good read is older than two refreshes.
private struct StaleClock: View {
    let readAt: Date
    let refresh: TimeInterval

    var body: some View {
        TimelineView(.everyMinute) { context in
            if PlanUsage.isStale(readAt: readAt, refresh: refresh, now: context.date) {
                Image(systemName: "clock")
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .help("Last good read \(UsageFormat.reset(readAt, now: context.date)). Gili couldn't read it since.")
            }
        }
    }
}

/// A plain button around a figure, for the used-or-left and reset switches.
struct SwitchButton<Label: View>: View {
    let help: String
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

func amountHelp(_ display: UsageDisplay) -> String {
    display.amount == .left ? "Click to show what's used, on every card" : "Click to show what's left, on every card"
}

// MARK: Balances

/// A small card with one dollar figure, for Anthropic.
private struct BalanceCard: View {
    /// What the card shows: a balance, which can switch to used, or spend, which can't.
    enum Figure {
        case balance(PlanBalance)
        case spend(Double, label: String)
    }

    let card: String
    let title: String
    let state: UsageCardState<PlanUsage>
    let note: String?
    /// The figure, picked from the card's reading.
    let figure: (PlanUsage) -> Figure?
    @Environment(UsageDisplay.self) private var display

    var body: some View {
        UsageCard(card: card, title: title, state: state, updated: \.fetchedAt, showsUpdated: false, refresh: AIUsageService.keyedInterval) { value in
            let (amount, caption, balance) = parts(figure(value))
            // Spend is always money. A balance's caption shows money once it reads "of $20 used".
            let isPrivate = balance?.isPrivate ?? true
            let captionIsPrivate = isPrivate && balance.map { $0.shows(display.amount) == .used && $0.total != nil } == true
            VStack(alignment: .leading, spacing: 1) {
                let big = Text(amount)
                    .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .privateValue(isPrivate)
                if balance?.total != nil {
                    SwitchButton(help: amountHelp(display)) { display.toggleAmount() } label: { big }
                } else {
                    big
                }
                Group {
                    if let note {
                        Text(note).foregroundStyle(.orange)
                    } else {
                        Text("\(caption) · \(value.fetchedAt, format: .relative(presentation: .numeric, unitsStyle: .narrow))")
                            .foregroundStyle(.secondary)
                            .privateValue(captionIsPrivate)
                    }
                }
                .font(.caption2)
                .lineLimit(2)
            }
        }
    }

    private func parts(_ figure: Figure?) -> (String, String, PlanBalance?) {
        switch figure {
        case .balance(let balance):
            (balance.figure(balance.amount(display.amount)), balance.caption(display.amount), balance)
        case .spend(let cost, let label):
            (UsageFormat.usd(cost), label, nil)
        case nil:
            ("–", "", nil)
        }
    }
}

// MARK: Formatting

enum UsageFormat {
    static func usd(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")).precision(.fractionLength(value >= 1000 ? 0 : 2)))
    }

    /// "14:30" today, "Mon 09:00" within the week, or "7 Jan 09:00" further out, in the chosen clock.
    static func reset(_ date: Date, now: Date = .now, locale: Locale = .current, clock: ClockStyle = TimeFormat.shared.clock) -> String {
        let time = date.formatted(TimeFormat.style(for: clock, locale: locale))
        guard !Calendar.current.isDate(date, inSameDayAs: now) else { return time }
        // A weekday is clear within the coming week. Further out, the date is.
        if date.timeIntervalSince(now) > 6 * 86400 {
            return "\(date.formatted(.dateTime.day().month(.abbreviated).locale(locale))) \(time)"
        }
        return "\(date.formatted(.dateTime.weekday(.abbreviated).locale(locale))) \(time)"
    }

    /// 950, 12.3K, 4.5M, 1.2B.
    static func tokens(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(Locale(identifier: "en_US")))
    }
}
