import CoreGraphics

/// Sizes of the island in each mode, derived from the notch.
enum IslandMetrics {
    /// The width of the flare on each top corner.
    static let flare: CGFloat = 6
    /// The extra width on each side of the notch in peek.
    static let wing: CGFloat = 40
    static let popBodyHeight: CGFloat = 56
    static let popMinWidth: CGFloat = 320
    static let openSize = CGSize(width: 640, height: 300)

    static func size(for mode: IslandMode, geometry: NotchGeometry) -> CGSize {
        let notch = geometry.notchSize
        switch mode {
        case .closed:
            return CGSize(width: notch.width + 2 * flare, height: notch.height)
        case .peek:
            return CGSize(width: notch.width + 2 * wing + 2 * flare, height: notch.height)
        case .pop:
            let width = max(notch.width + 2 * wing, popMinWidth)
            return CGSize(width: width + 2 * flare, height: notch.height + popBodyHeight)
        case .open:
            return CGSize(width: openSize.width + 2 * flare, height: notch.height + openSize.height)
        }
    }

    static func bottomRadius(for mode: IslandMode) -> CGFloat {
        switch mode {
        case .closed, .peek: 10
        case .pop: 18
        case .open: 24
        }
    }
}
