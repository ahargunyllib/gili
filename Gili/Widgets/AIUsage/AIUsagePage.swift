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
                    BalanceCard(title: "OpenRouter", label: "left", state: service.openRouter, note: service.openRouterNote,
                                amount: { $0.balances.first?.amount })
                    BalanceCard(title: "Anthropic", label: Date.now.formatted(.dateTime.month(.abbreviated)), state: service.anthropic, note: service.anthropicNote,
                                amount: { $0.history(.thisMonth)?.cost })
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
        UsageCard(title: fullTitle, state: state, updated: \.fetchedAt) { usage in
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
                    Text("\(balance.label) left")
                        .font(.caption.monospacedDigit())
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
struct UsageCard<Value: Equatable, Content: View>: View {
    let title: String
    let state: UsageCardState<Value>
    var updated: (Value) -> Date?
    @ViewBuilder var content: (Value) -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 4)
                if let value = state.value, let date = updated(value) {
                    Text(date, format: .relative(presentation: .named))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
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
        UsageCard(title: title, state: state, updated: \.fetchedAt) { usage in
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

/// How much of a limit is used, as shown: "34%", "$3.20 of $10" or "12 credits".
private func usedText(_ limit: PlanLimit) -> String {
    switch limit.unit {
    case .percent:
        return "\(Int(limit.used.rounded()))%"
    case .dollars:
        let used = UsageFormat.usd(limit.used)
        return limit.cap.map { "\(used) of \(UsageFormat.usd($0))" } ?? used
    case .count(let noun):
        let used = limit.used.formatted(.number.precision(.fractionLength(0...1)))
        return limit.cap.map { "\(used) of \($0.formatted(.number.precision(.fractionLength(0...1)))) \(noun)" } ?? "\(used) \(noun)"
    }
}

/// One per-model weekly window, like "● Opus 34%".
private struct ModelLimit: View {
    let limit: PlanLimit

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(limitTint(limit.percent ?? 0))
                .frame(width: 6, height: 6)
            Text(limit.shortTitle)
                .foregroundStyle(.secondary)
            Text(usedText(limit))
                .monospacedDigit()
                .fontWeight(.semibold)
        }
        .font(.caption2)
        .help(limit.resetsAt.map { "\(limit.title) resets \(UsageFormat.reset($0))" } ?? limit.title)
    }
}

private struct LimitRow: View {
    let limit: PlanLimit

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(limit.title)
                Spacer()
                Text(usedText(limit))
                    .monospacedDigit()
                    .fontWeight(.semibold)
            }
            .font(.caption)
            // A limit with no cap has nothing to fill, so it shows no bar.
            if let percent = limit.percent {
                GeometryReader { proxy in
                    Capsule()
                        .fill(.white.opacity(0.15))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(limitTint(percent))
                                .frame(width: max(4, proxy.size.width * min(percent, 100) / 100))
                        }
                }
                .frame(height: 5)
            }
            if let resetsAt = limit.resetsAt {
                Text("Resets \(UsageFormat.reset(resetsAt))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Balances

/// A small card with one dollar figure, for OpenRouter and Anthropic.
private struct BalanceCard: View {
    let title: String
    let label: String
    let state: UsageCardState<PlanUsage>
    let note: String?
    /// The figure, picked from the card's reading.
    let amount: (PlanUsage) -> Double?

    var body: some View {
        UsageCard(title: title, state: state, updated: { _ in nil }) { value in
            VStack(alignment: .leading, spacing: 1) {
                Text(amount(value).map(UsageFormat.usd) ?? "–")
                    .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Group {
                    if let note {
                        Text(note).foregroundStyle(.orange)
                    } else {
                        Text("\(label) · \(value.fetchedAt, format: .relative(presentation: .numeric, unitsStyle: .narrow))")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption2)
                .lineLimit(2)
            }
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
