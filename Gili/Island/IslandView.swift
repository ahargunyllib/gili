import SwiftUI

/// The island: a black notch-shaped surface hanging from the top of the screen.
/// Its size and content follow `Island.mode`.
struct IslandView: View {
    let island: Island
    let host: WidgetHost
    let geometry: NotchGeometry

    static let motion = Animation.spring(duration: 0.35, bounce: 0.18)
    /// The coordinate space that `Island.tabFrames` uses: the hosting view's own.
    static let space = "island"

    var body: some View {
        let mode = island.mode
        let size = IslandMetrics.size(for: mode, geometry: geometry)
        let shape = NotchShape(topRadius: IslandMetrics.flare, bottomRadius: IslandMetrics.bottomRadius(for: mode))

        ZStack(alignment: .top) {
            shape.fill(.black)
            content(for: mode)
                .padding(.horizontal, IslandMetrics.flare)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(Self.motion, value: mode)
        .coordinateSpace(.named(Self.space))
    }

    @ViewBuilder
    private func content(for mode: IslandMode) -> some View {
        switch mode {
        case .closed:
            EmptyView()
        case .peek:
            if let peek = island.activePeek {
                PeekRow(peek: peek, geometry: geometry)
                    .transition(.opacity)
            }
        case .pop:
            if let pop = island.currentPop {
                PopView(pop: pop, island: island, geometry: geometry)
                    .id(pop.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
            }
        case .open:
            OpenPanel(island: island, host: host, geometry: geometry)
                .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .top)))
        }
    }
}

/// The peek row: one view in each wing, with the notch between them.
private struct PeekRow: View {
    let peek: PeekContent
    let geometry: NotchGeometry

    var body: some View {
        HStack(spacing: 0) {
            peek.leading
                .frame(width: IslandMetrics.wing)
            Color.clear
                .frame(width: geometry.notchSize.width)
            peek.trailing
                .frame(width: IslandMetrics.wing)
        }
        .frame(height: geometry.notchSize.height)
    }
}

private struct PopView: View {
    let pop: Pop
    let island: Island
    let geometry: NotchGeometry

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: geometry.notchSize.height)
            HStack(spacing: 10) {
                if let symbol = pop.symbol {
                    Image(systemName: symbol)
                        .font(.title3)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(pop.title)
                        .font(.headline)
                    if let detail = pop.detail {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                if let action = pop.action {
                    Button(action.title) { island.performPopAction() }
                        .buttonStyle(.borderedProminent)
                        .tint(.white.opacity(0.2))
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 18)
            .frame(maxHeight: .infinity)
        }
    }
}

/// The open panel: a tab per enabled widget along the top, and the selected widget's page.
private struct OpenPanel: View {
    let island: Island
    let host: WidgetHost
    let geometry: NotchGeometry

    var body: some View {
        let widgets = host.enabledWidgets
        let selected = widgets.first { $0.id == island.selectedTab } ?? widgets.first

        VStack(spacing: 0) {
            Color.clear.frame(height: geometry.notchSize.height)
            if let selected {
                TabBar(widgets: widgets, selectedID: selected.id, island: island) { island.selectedTab = $0 }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                selected.pageView
                    .id(selected.id)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                WidgetUnavailableView(
                    title: "No widgets",
                    message: "Turn a widget on in Settings.",
                    symbol: "square.grid.2x2"
                )
            }
        }
    }
}

private struct TabBar: View {
    let widgets: [any GiliWidget]
    let selectedID: String
    let island: Island
    let select: (String) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(widgets, id: \.id) { widget in
                let isSelected = widget.id == selectedID
                Button {
                    select(widget.id)
                } label: {
                    // Only the selected tab shows its title, so every tab fits on one row.
                    Label(widget.title, systemImage: widget.symbol)
                        .labelStyle(TabLabelStyle(showsTitle: isSelected))
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(isSelected ? Color.white.opacity(0.16) : .clear, in: Capsule())
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(widget.title)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(IslandView.space)) } action: {
                    island.tabFrames[widget.id] = $0
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct TabLabelStyle: LabelStyle {
    let showsTitle: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            if showsTitle { configuration.title }
        }
    }
}
