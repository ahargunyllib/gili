import CoreGraphics

/// Sizes of the island in each mode, derived from the notch.
enum IslandMetrics {
    /// The width of the flare on each top corner.
    static let flare: CGFloat = 6
    static let popBodyHeight: CGFloat = 56
    /// The line under the notch in a peek that has one.
    static let peekBelowHeight: CGFloat = 26
    /// A peek with a line under the notch is at least this wide, so the line has room.
    static let peekBelowMinWidth: CGFloat = 360
    static let popMinWidth: CGFloat = 320

    static func size(
        for mode: IslandMode,
        geometry: NotchGeometry,
        layout: IslandLayout = IslandLayout(),
        peekBelow: Bool = false
    ) -> CGSize {
        let notch = geometry.notchSize
        let wing = layout.wing
        let openSize = layout.openSize
        switch mode {
        case .closed:
            return CGSize(width: notch.width + 2 * flare, height: notch.height)
        case .peek:
            let width = notch.width + 2 * wing
            guard peekBelow else { return CGSize(width: width + 2 * flare, height: notch.height) }
            return CGSize(width: max(width, peekBelowMinWidth) + 2 * flare, height: notch.height + peekBelowHeight)
        case .pop:
            let width = max(notch.width + 2 * wing, popMinWidth)
            return CGSize(width: width + 2 * flare, height: notch.height + popBodyHeight)
        case .open:
            return CGSize(width: openSize.width + 2 * flare, height: notch.height + openSize.height)
        }
    }

    static func bottomRadius(for mode: IslandMode, peekBelow: Bool = false) -> CGFloat {
        switch mode {
        case .peek where peekBelow: 14
        case .closed, .peek: 10
        case .pop: 18
        case .open: 24
        }
    }
}
