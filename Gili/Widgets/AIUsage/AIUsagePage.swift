import SwiftUI

/// The AI tab: the T3 Code card on the left, the other sources stacked beside it, then a
/// card for each coding tool set up on this Mac. With tool cards, the row scrolls sideways.
struct AIUsagePage: View {
    let service: AIUsageService

    var body: some View {
        let plans = service.shownPlans
        Group {
            if plans.isEmpty {
                mainCards(t3Width: nil)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        mainCards(t3Width: 330)
                        ForEach(plans, id: \.id) { provider in
                            PlanCard(
                                title: provider.title,
                                state: service.plans[provider.id] ?? .loading,
                                note: service.planNotes[provider.id],
                                signIn: service.needsSignIn.contains(provider.id) ? { SignInRunner.run(provider.signIn) } : nil
                            )
                            .frame(width: 200)
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .scrollIndicators(.never)
            }
        }
        .environment(service.display)
        .onAppear { service.refreshT3() }
        .task { await service.readPlansWhileOpen() }
    }

    private func mainCards(t3Width: CGFloat?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            T3Card(state: service.t3)
                .frame(maxWidth: t3Width ?? .infinity, maxHeight: .infinity)
                .frame(width: t3Width)
            VStack(spacing: 10) {
                ClaudeCard(state: service.claude, note: service.claudeNote)
                HStack(spacing: 10) {
                    BalanceCard(title: "OpenRouter", state: service.openRouter, note: service.openRouterNote,
                                figure: { $0.balances.first.map(BalanceCard.Figure.balance) })
                    // Spend has no cap, so it shows as spend, never used or left.
                    BalanceCard(title: "Anthropic", state: service.anthropic, note: service.anthropicNote,
                                figure: { usage in
                                    usage.history(.thisMonth)?.cost.map { .spend($0, label: Date.now.formatted(.dateTime.month(.abbreviated))) }
                                })
                }
                .frame(height: 84)
            }
            .frame(width: 236)
        }
        .frame(maxWidth: t3Width == nil ? .infinity : nil, maxHeight: .infinity)
    }
}

// MARK: Coding tool plans

/// One coding tool's plan: each limit as a bar with its reset, and credits or balance left.
struct PlanCard: View {
    let title: String
    let state: UsageCardState<PlanUsage>
    let note: String?
    /// Set when the tool needs a sign-in. The button runs the tool's own login.
    let signIn: (() -> Void)?

    private var fullTitle: String {
        guard let plan = state.value?.plan else { return title }
        return "\(title) \(plan)"
    }

    var body: some View {
        UsageCard(title: fullTitle, state: state, updated: \.fetchedAt, refresh: AIUsageService.pageInterval) { usage in
            VStack(alignment: .leading, spacing: 7) {
                ForEach(usage.limits.prefix(3)) { limit in
                    LimitRow(limit: limit)
                }
                if usage.limits.isEmpty {
                    Text("No limits to show")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(usage.balances) { balance in
                    BalanceLine(balance: balance)
                }
                if let note {
                    Text(note)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let signIn {
                Button("Sign in", action: signIn)
                    .controlSize(.small)
                    .padding(10)
            }
        }
    }
}

// MARK: Card chrome

/// The frame every source card shares: a title, a "last updated" time, and the content.
/// With a refresh interval, a clock marks a last good read older than two refreshes.
struct UsageCard<Value: Equatable, Content: View>: View {
    let title: String
    let state: UsageCardState<Value>
    var updated: (Value) -> Date?
    var showsUpdated = true
    var refresh: TimeInterval?
    @ViewBuilder var content: (Value) -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.callout.weight(.semibold))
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
    let state: UsageCardState<T3UsageReport>

    var body: some View {
        UsageCard(title: "T3 Code", state: state, updated: \.readAt) { report in
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    Figure(label: "Today", value: UsageFormat.usd(report.todayUsd))
                    Figure(label: "This week", value: UsageFormat.usd(report.weekUsd))
                    Figure(label: report.monthLabel, value: UsageFormat.usd(report.monthUsd))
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
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
            }
        }
    }
}

private struct Figure: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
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
    let state: UsageCardState<PlanUsage>
    let note: String?

    private var title: String {
        guard let plan = state.value?.plan else { return "Claude" }
        return "Claude \(plan)"
    }

    var body: some View {
        UsageCard(title: title, state: state, updated: \.fetchedAt, refresh: ClaudeLimitsPolicy.interval) { usage in
            VStack(alignment: .leading, spacing: 7) {
                ForEach(usage.limits.prefix(2)) { limit in
                    LimitRow(limit: limit)
                }
                // The per-model weekly windows, on one line to fit the card. Hover for resets.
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
}

/// The color for how much of a window is used.
private func limitTint(_ percent: Double) -> Color {
    switch percent {
    case 95...: .red
    case 80...: .orange
    default: .green
    }
}

/// One per-model weekly window, like "● Opus 66%". Click to switch used or left.
private struct ModelLimit: View {
    let limit: PlanLimit
    @Environment(UsageDisplay.self) private var display

    /// The hover text: the full amount, the reset, and what a click does.
    private var help: String {
        let reset = limit.resetsAt.map { " " + UsageFormat.resetLine($0, shown: display.reset) + "." } ?? ""
        let pace = Pace(limit: limit)?.projectionText().map { " \($0)." } ?? ""
        return "\(limit.title): \(limit.amountText(display.amount)).\(reset)\(pace) \(amountHelp(display))."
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
                Text(limit.shortAmountText(display.amount))
                    .monospacedDigit()
                    .fontWeight(.semibold)
            }
            .font(.caption2)
        }
    }
}

private struct LimitRow: View {
    let limit: PlanLimit
    @Environment(UsageDisplay.self) private var display

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(limit.title)
                Spacer()
                SwitchButton(help: amountHelp(display)) {
                    display.toggleAmount()
                } label: {
                    Text(limit.amountText(display.amount))
                        .monospacedDigit()
                        .fontWeight(.semibold)
                }
            }
            .font(.caption)
            // A limit with no cap has nothing to fill, so it shows no bar.
            // The bar fills what the amount shows; its color always follows what is used.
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
            if let resetsAt = limit.resetsAt {
                ResetText(date: resetsAt)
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
        let text = Text(balance.amountText(display.amount))
            .font(.caption.monospacedDigit())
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
private struct SwitchButton<Label: View>: View {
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

private func amountHelp(_ display: UsageDisplay) -> String {
    display.amount == .left ? "Click to show what's used, on every card" : "Click to show what's left, on every card"
}

// MARK: Balances

/// A small card with one dollar figure, for OpenRouter and Anthropic.
private struct BalanceCard: View {
    /// What the card shows: a balance, which can switch to used, or spend, which can't.
    enum Figure {
        case balance(PlanBalance)
        case spend(Double, label: String)
    }

    let title: String
    let state: UsageCardState<PlanUsage>
    let note: String?
    /// The figure, picked from the card's reading.
    let figure: (PlanUsage) -> Figure?
    @Environment(UsageDisplay.self) private var display

    var body: some View {
        UsageCard(title: title, state: state, updated: \.fetchedAt, showsUpdated: false, refresh: AIUsageService.keyedInterval) { value in
            let (amount, caption, balance) = parts(figure(value))
            VStack(alignment: .leading, spacing: 1) {
                let big = Text(amount)
                    .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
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
