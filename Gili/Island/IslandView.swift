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
        let widgets = host.tabWidgets
        let selected = widgets.first { $0.id == island.selectedTab } ?? widgets.first

        VStack(spacing: 0) {
            Color.clear.frame(height: geometry.notchSize.height)
            if let selected {
                TabBar(widgets: widgets, selectedID: selected.id, island: island, host: host) { island.selectedTab = $0 }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                selected.pageView
                    .id(selected.id)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    WidgetUnavailableView(
                        title: "No tabs",
                        message: "Turn a widget on, or show its tab, in Settings.",
                        symbol: "square.grid.2x2"
                    )
                    Button("Open Settings") { island.showSettings(nil) }
                        .controlSize(.small)
                }
            }
        }
    }
}

/// The tabs, and a Settings button at the end. Drag a tab sideways to move it.
/// Right-click a tab to move it, hide it or open its settings.
private struct TabBar: View {
    let widgets: [any GiliWidget]
    let selectedID: String
    let island: Island
    let host: WidgetHost
    let select: (String) -> Void
    /// The tab being dragged, so it can be drawn lifted.
    @State private var dragging: String?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(widgets, id: \.id) { widget in
                tab(widget)
            }
            Spacer(minLength: 0)
            Button {
                island.showSettings(selectedID)
            } label: {
                Image(systemName: "gearshape")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .animation(.spring(duration: 0.25), value: widgets.map(\.id))
    }

    private func tab(_ widget: any GiliWidget) -> some View {
        let isSelected = widget.id == selectedID
        return Button {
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
        .scaleEffect(dragging == widget.id ? 1.08 : 1)
        .opacity(dragging == nil || dragging == widget.id ? 1 : 0.7)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(IslandView.space)) } action: {
            island.tabFrames[widget.id] = $0
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named(IslandView.space))
                .onChanged { value in
                    dragging = widget.id
                    let index = TabReorder.index(
                        of: widget.id,
                        at: value.location.x,
                        in: widgets.map(\.id),
                        frames: island.tabFrames
                    )
                    host.moveTab(widget.id, toTabIndex: index)
                }
                .onEnded { _ in dragging = nil }
        )
        .contextMenu {
            Button("Move Left") { host.moveTab(widget.id, by: -1) }
                .disabled(widgets.first?.id == widget.id)
            Button("Move Right") { host.moveTab(widget.id, by: 1) }
                .disabled(widgets.last?.id == widget.id)
            Divider()
            Button("Hide Tab") { host.setShowsTab(false, for: widget.id) }
            Button("Turn Off \(widget.title)") { host.setEnabled(false, for: widget) }
            Divider()
            Button("\(widget.title) Settings…") { island.showSettings(widget.id) }
        }
    }
}

/// Where a dragged tab goes: past every other tab whose middle the pointer has passed.
/// Counting only the other tabs keeps a swap from flipping back under a still pointer.
enum TabReorder {
    static func index(of id: String, at x: CGFloat, in tabs: [String], frames: [String: CGRect]) -> Int {
        tabs.filter { $0 != id }.filter { (frames[$0]?.midX ?? .infinity) < x }.count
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
