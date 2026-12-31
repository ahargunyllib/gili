import SwiftUI

/// The island: a black notch-shaped surface hanging from the top of the screen.
/// Its size and content follow `Island.mode`.
struct IslandView: View {
    let island: Island
    let host: WidgetHost
    let settings: AppSettings
    let geometry: NotchGeometry
    /// The coordinate space that `Island.tabFrames` uses: the hosting view's own.
    static let space = "island"

    var body: some View {
        let mode = island.mode
        let below = island.peekHasBelow
        let size = IslandMetrics.size(for: mode, geometry: geometry, layout: settings.layout, peekBelow: below)
        let shape = NotchShape(topRadius: IslandMetrics.flare, bottomRadius: IslandMetrics.bottomRadius(for: mode, peekBelow: below))

        // Each mode's content is laid out at that mode's own size, and the shape only masks it.
        // So the content never reflows while the island grows or shrinks around it.
        ZStack(alignment: .top) {
            content(for: mode, size: size)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .background(shape.fill(settings.surface.fill))
        .clipShape(shape)
        .overlay {
            if settings.surface == .outlined && mode != .closed {
                shape.stroke(.white.opacity(0.18), lineWidth: 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .tint(settings.accent.color)
        .environment(\.colorScheme, .dark)
        .animation(Self.animation(to: mode, motion: settings.motion), value: mode)
        .animation(settings.motion.animation, value: settings.layout)
        .animation(settings.motion.animation, value: below)
        .coordinateSpace(.named(Self.space))
    }

    /// A little bounce when the island grows into the panel or a pop, and none when it
    /// goes back to peek or closed.
    static func animation(to mode: IslandMode, motion: AppSettings.Motion) -> Animation? {
        switch mode {
        case .open, .pop: motion.animation
        case .peek, .closed: motion.shrinkAnimation
        }
    }

    /// Content comes in just after the island starts to grow, and leaves fast, before the
    /// island shrinks over it.
    private static func contentTransition(scale: CGFloat) -> AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: scale, anchor: .top))
                .animation(.spring(duration: 0.3, bounce: 0).delay(0.05)),
            removal: .opacity.animation(.easeOut(duration: 0.1))
        )
    }

    /// The content for `mode`, fixed at `size`. A view on its way out keeps its own size.
    @ViewBuilder
    private func content(for mode: IslandMode, size: CGSize) -> some View {
        switch mode {
        case .closed:
            EmptyView()
        case .peek:
            if let peek = island.activePeek {
                PeekRow(peek: peek, geometry: geometry, wing: settings.layout.wing)
                    .modifier(FixedContent(size: size))
                    .transition(Self.contentTransition(scale: 1))
            }
        case .pop:
            if let pop = island.currentPop {
                PopView(pop: pop, island: island, geometry: geometry)
                    .environment(\.blursPrivate, island.isScreenCaptured)
                    .modifier(FixedContent(size: size))
                    .id(pop.id)
                    .transition(Self.contentTransition(scale: 0.9))
            }
        case .open:
            OpenPanel(island: island, host: host, settings: settings, geometry: geometry)
                .modifier(FixedContent(size: size))
                .transition(Self.contentTransition(scale: 0.94))
        }
    }
}

/// Lays content out inside the flares, at a fixed size, from the top.
private struct FixedContent: ViewModifier {
    let size: CGSize

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, IslandMetrics.flare)
            .frame(width: size.width, height: size.height, alignment: .top)
    }
}

/// The peek row: one view in each wing, with the notch between them.
private struct PeekRow: View {
    let peek: PeekContent
    let geometry: NotchGeometry
    let wing: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                peek.leading
                    .frame(width: wing)
                Color.clear
                    .frame(width: geometry.notchSize.width)
                peek.trailing
                    .frame(width: wing)
            }
            .frame(height: geometry.notchSize.height)
            if let below = peek.below {
                below
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity)
                    .frame(height: IslandMetrics.peekBelowHeight, alignment: .top)
                    .transition(.opacity)
            }
        }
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
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.tint)
                        .frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(pop.title)
                        .font(.system(size: 14, weight: .semibold))
                    if let detail = pop.detail {
                        Text(detail)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .privateValue(pop.detailIsPrivate)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                if let level = pop.level {
                    LevelBar(level: level)
                        .frame(width: 120, height: 6)
                }
                if let action = pop.action {
                    Button(action.title) { island.performPopAction() }
                        .buttonStyle(.islandProminent)
                }
            }
            .padding(.horizontal, 18)
            .frame(maxHeight: .infinity)
        }
    }
}

/// A pop's level, like the volume.
private struct LevelBar: View {
    let level: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15))
                Capsule()
                    .fill(.tint)
                    .frame(width: proxy.size.width * min(max(level, 0), 1))
            }
        }
        .animation(.spring(duration: 0.2), value: level)
    }
}

/// The open panel: the page title and Settings beside the notch, the selected widget's page,
/// and a dock of tabs along the bottom.
private struct OpenPanel: View {
    let island: Island
    let host: WidgetHost
    let settings: AppSettings
    let geometry: NotchGeometry

    var body: some View {
        let widgets = host.tabWidgets
        let selected = widgets.first { $0.id == island.selectedTab } ?? widgets.first

        VStack(spacing: 0) {
            HeaderRow(selected: selected, island: island, notchWidth: geometry.notchSize.width)
                .frame(height: geometry.notchSize.height)
            if let selected {
                Group {
                    if island.showsKeyList {
                        KeyList(widget: selected, shortcut: island.openShortcut())
                    } else {
                        selected.pageView
                            .id(selected.id)
                    }
                }
                .buttonStyle(.island)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                TabBar(widgets: widgets, selectedID: selected.id, island: island, host: host, settings: settings) { island.selectedTab = $0 }
                    .padding(.horizontal, 24)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(.white.opacity(0.07))
                            .frame(height: 1)
                            .padding(.horizontal, 18)
                    }
            } else {
                VStack(spacing: 10) {
                    WidgetUnavailableView(
                        title: "No tabs",
                        message: "Turn a widget on, or show its tab, in Settings.",
                        symbol: "square.grid.2x2"
                    )
                    Button("Open Settings") { island.showSettings(nil) }
                        .buttonStyle(.island)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }
}

/// The row beside the notch: the selected page's title on the left, and the date and a
/// Settings button on the right.
private struct HeaderRow: View {
    let selected: (any GiliWidget)?
    let island: Island
    let notchWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                if let selected {
                    Image(systemName: selected.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tint)
                    Text(selected.title)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: notchWidth)
            HStack(spacing: 4) {
                Text(Date.now, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button {
                    island.showsKeyList.toggle()
                } label: {
                    Image(systemName: "keyboard")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(island.showsKeyList ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Keys (?)")
                Button {
                    island.showSettings(selected?.id)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Settings (⌘,)")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
    }
}

/// The dock of tabs along the bottom. The selected tab is white with a dot under it.
/// Drag a tab sideways to move it. Right-click a tab to move it, hide it or open its settings.
private struct TabBar: View {
    let widgets: [any GiliWidget]
    let selectedID: String
    let island: Island
    let host: WidgetHost
    let settings: AppSettings
    let select: (String) -> Void
    /// The tab being dragged, so it can be drawn lifted.
    @State private var dragging: String?

    var body: some View {
        Group {
            if settings.tabStyle == .allTitles {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(widgets, id: \.id) { tab($0, spread: false) }
                        }
                    }
                    .onAppear { proxy.scrollTo(selectedID, anchor: .center) }
                    .onChange(of: selectedID) { proxy.scrollTo(selectedID, anchor: .center) }
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(widgets, id: \.id) { tab($0, spread: true) }
                }
            }
        }
        .animation(.spring(duration: 0.25), value: widgets.map(\.id))
    }

    private func showsTitle(_ isSelected: Bool) -> Bool {
        switch settings.tabStyle {
        case .selectedTitle: isSelected
        case .iconsOnly: false
        case .allTitles: true
        }
    }

    /// One tab. A spread tab takes an equal share of the dock's width.
    private func tab(_ widget: any GiliWidget, spread: Bool) -> some View {
        let isSelected = widget.id == selectedID
        let number = widgets.firstIndex { $0.id == widget.id }.map { $0 + 1 }
        return Button {
            select(widget.id)
        } label: {
            VStack(spacing: 4) {
                Label(widget.title, systemImage: widget.symbol)
                    .labelStyle(TabLabelStyle(showsTitle: showsTitle(isSelected)))
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .fixedSize()
                    .frame(height: 18)
                    .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.4))
                Circle()
                    .fill(isSelected ? settings.accent.color : .clear)
                    .frame(width: 4, height: 4)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(maxWidth: spread ? .infinity : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(number.map { $0 < 9 ? "\(widget.title) (⌘\($0))" : widget.title } ?? widget.title)
        .id(widget.id)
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

/// The keys that work now: the selected page's own, then the island's.
private struct KeyList: View {
    let widget: any GiliWidget
    let shortcut: String?

    var body: some View {
        let page = widget.keyCommands.map { (keys: $0.key.label, title: $0.title) }
        let island = IslandKeyList.rows + (shortcut.map { [(keys: $0, title: "Open or close from any app")] } ?? [])
        HStack(alignment: .top, spacing: 28) {
            column(widget.title, page.isEmpty ? [(keys: "", title: "No keys of its own")] : page)
            column("Island", island)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func column(_ title: String, _ rows: [(keys: String, title: String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                ForEach(rows, id: \.title) { row in
                    GridRow {
                        Text(row.keys)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.tint)
                            .gridColumnAlignment(.trailing)
                        Text(row.title)
                            .font(.callout)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
