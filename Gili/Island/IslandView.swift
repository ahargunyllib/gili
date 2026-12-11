import SwiftUI

/// The island: a black notch-shaped surface hanging from the top of the screen.
/// Its size and content follow `Island.mode`.
struct IslandView: View {
    let island: Island
    let geometry: NotchGeometry

    static let motion = Animation.spring(duration: 0.35, bounce: 0.18)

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
            OpenPanel(island: island, geometry: geometry)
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

/// The open panel. The tab bar and the widget pages arrive with the widget registry.
private struct OpenPanel: View {
    let island: Island
    let geometry: NotchGeometry

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: geometry.notchSize.height)
            Text("No widgets yet")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
