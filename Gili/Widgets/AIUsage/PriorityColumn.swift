import SwiftUI

/// The priority groups, as the first column of the AI page: what is running out, what to use
/// before it resets, the cards that can't read, then what's used up and what's fine, folded.
/// When everything is fine it's one short "All clear" line. A small button beside the first
/// group copies the column as a picture.
struct PriorityColumn: View {
    let board: PriorityBoard
    let now: Date
    /// True for a moment after the column was copied, while "Copied" shows.
    let copied: Bool
    /// Copies the column as a picture, given the groups I opened. Nil hides the button.
    let copy: ((Set<PriorityBoard.Group>) -> Void)?
    /// The folded groups I opened. Not saved: they fold again next time.
    @State private var unfolded: Set<PriorityBoard.Group>
    @Environment(\.drawsPicture) private var drawsPicture

    static let width: CGFloat = 210

    init(
        board: PriorityBoard,
        now: Date = .now,
        unfolded: Set<PriorityBoard.Group> = [],
        copied: Bool = false,
        copy: ((Set<PriorityBoard.Group>) -> Void)? = nil
    ) {
        self.board = board
        self.now = now
        self.copied = copied
        self.copy = copy
        _unfolded = State(initialValue: unfolded)
    }

    /// Everything is fine and folded: one short line, as narrow as its words.
    private var isCompact: Bool { board.isAllClear && !unfolded.contains(.allClear) }

    var body: some View {
        // No title: each group names itself, and the island has no height to spare.
        VStack(alignment: .leading, spacing: 8) {
            if isCompact {
                headerRow(.allClear)
            } else if drawsPicture {
                // A picture shows every group in full, with nothing to scroll.
                groups
            } else {
                ScrollView(.vertical) { groups }
                    .scrollIndicators(.never)
            }
        }
        .padding(12)
        .frame(width: isCompact ? nil : Self.width, alignment: .topLeading)
        .frame(maxHeight: isCompact || drawsPicture ? nil : .infinity, alignment: .top)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .top) {
            if copied {
                CopiedBadge().padding(.top, 6)
            }
        }
        .frame(maxHeight: drawsPicture ? nil : .infinity, alignment: .top)
    }

    private var groups: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(board.groups, id: \.self) { group in
                section(group)
            }
        }
    }

    /// A group's header, with the copy button beside the first one. A picture has no button.
    @ViewBuilder private func headerRow(_ group: PriorityBoard.Group) -> some View {
        if let copy, !drawsPicture, group == board.groups.first {
            HStack(spacing: 6) {
                header(group)
                if !group.isFolded {
                    Spacer(minLength: 4)
                }
                Button {
                    copy(unfolded)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Copy as picture, with names left out")
            }
        } else {
            header(group)
        }
    }

    @ViewBuilder private func section(_ group: PriorityBoard.Group) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            headerRow(group)
            if !group.isFolded || unfolded.contains(group) {
                if group == .needsAttention {
                    ForEach(board.needsAttention) { AttentionRow(attention: $0) }
                } else {
                    ForEach(board.entries(group)) { PriorityRow(entry: $0, group: group, now: now) }
                }
            }
        }
    }

    /// The group's name and count. A folded group's header opens and closes it.
    @ViewBuilder private func header(_ group: PriorityBoard.Group) -> some View {
        let label = HStack(spacing: 5) {
            Image(systemName: group.symbol)
                .foregroundStyle(group.tint)
            Text(group.title)
            Text("\(board.count(group))")
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if group.isFolded && !drawsPicture {
                Spacer(minLength: 0)
                Image(systemName: unfolded.contains(group) ? "chevron.up" : "chevron.down")
                    .foregroundStyle(.secondary)
                    .font(.caption2.weight(.semibold))
            }
        }
        .font(.caption.weight(.semibold))
        if group.isFolded && !drawsPicture {
            Button {
                if unfolded.contains(group) { unfolded.remove(group) } else { unfolded.insert(group) }
            } label: {
                label.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(unfolded.contains(group) ? "Click to fold" : "Click to show each limit")
        } else {
            label
        }
    }
}

extension PriorityBoard.Group {
    var symbol: String {
        switch self {
        case .runningOut: "flame.fill"
        case .useItOrLoseIt: "hourglass"
        case .needsAttention: "exclamationmark.triangle.fill"
        case .usedUp: "gauge.with.needle.fill"
        case .allClear: "checkmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .runningOut: .orange
        case .useItOrLoseIt: .yellow
        case .needsAttention: .red
        case .usedUp: .secondary
        case .allClear: .green
        }
    }
}

/// One limit: a small ring with its pace tick, the card and limit, and the amount.
/// Right-click pins it to the island.
private struct PriorityRow: View {
    let entry: PriorityBoard.Entry
    let group: PriorityBoard.Group
    let now: Date
    @Environment(UsageDisplay.self) private var display
    @Environment(AIUsageService.self) private var service: AIUsageService?
    @Environment(\.drawsPicture) private var drawsPicture

    /// "12% left · Out in 1h 8m", "62% left · Resets in 5h", or the amount alone.
    private var detail: String {
        let amount = entry.limit.amountText(display.amount)
        switch group {
        case .runningOut:
            guard let runsOutAt = entry.runsOutAt else { return amount }
            return "\(amount) · Out in \(UsageFormat.countdown(to: runsOutAt, now: now))"
        case .useItOrLoseIt, .usedUp:
            guard let resetsAt = entry.limit.resetsAt else { return amount }
            return "\(amount) · \(UsageFormat.resetLine(resetsAt, shown: display.reset, now: now))"
        case .allClear, .needsAttention:
            return amount
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            LimitRing(limit: entry.limit, pace: entry.pace)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(entry.cardName) \(entry.limit.title)")
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                SwitchButton(help: entry.pace?.help(display.amount, now: now) ?? amountHelp(display)) {
                    display.toggleAmount()
                } label: {
                    Text(detail)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .privateValue(entry.limit.isPrivate)
                }
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            if let service, !drawsPicture {
                IslandPinButton(limit: entry.limit, service: service)
            }
        }
    }
}

/// A card that can't read, with its **Fix** button.
private struct AttentionRow: View {
    let attention: PriorityBoard.Attention
    @Environment(AIUsageService.self) private var service: AIUsageService?
    @Environment(\.drawsPicture) private var drawsPicture

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(.red)
                .frame(width: LimitRing.size, height: LimitRing.size)
                .background(Color.red.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(attention.cardName)
                    .font(.caption)
                    .lineLimit(1)
                Text(attention.problem.reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .help(attention.message ?? attention.problem.reason)
            Spacer(minLength: 4)
            if let fix = attention.fix, let service, !drawsPicture {
                Button(fix.title) { service.perform(fix) }
                    .controlSize(.small)
                    .fixedSize()
                    .help(fix.help)
            }
        }
    }
}

extension PriorityBoard.Fix {
    var title: String {
        switch self {
        case .signIn: "Sign in"
        case .typeKey: "Type key"
        }
    }

    var help: String {
        switch self {
        case .signIn: "Runs the tool's own sign-in"
        case .typeKey: "Opens Settings › AI usage to type the key again"
        }
    }
}

/// A limit as a small ring: it fills with what's used or left, in the limit's color, and the
/// pace tick sits where an even pace would be now.
struct LimitRing: View {
    let limit: PlanLimit
    let pace: Pace?
    @Environment(UsageDisplay.self) private var display

    static let size: CGFloat = 22
    private static let line: CGFloat = 3

    var body: some View {
        ZStack {
            Circle()
                .inset(by: Self.line / 2)
                .stroke(.white.opacity(0.15), lineWidth: Self.line)
            if let percent = limit.percent, let fill = limit.barPercent(display.amount) {
                Circle()
                    .inset(by: Self.line / 2)
                    .trim(from: 0, to: max(0.02, fill / 100))
                    .stroke(limitTint(percent), style: StrokeStyle(lineWidth: Self.line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            if let pace {
                Capsule()
                    .fill(.white.opacity(0.9))
                    .frame(width: 1.5, height: Self.line + 4)
                    .offset(y: -(Self.size - Self.line) / 2)
                    .frame(width: Self.size, height: Self.size)
                    .rotationEffect(.degrees(360 * pace.tick(display.amount) / 100))
            }
        }
        .frame(width: Self.size, height: Self.size)
    }
}
