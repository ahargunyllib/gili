import CoreGraphics

/// Sizes of the island in each state, derived from the notch.
enum IslandMetrics {
    /// The width of the flare on each top corner.
    static let flare: CGFloat = 6
    static let closedBottomRadius: CGFloat = 10

    /// Closed: exactly the notch, plus the two flares.
    static func closedSize(for geometry: NotchGeometry) -> CGSize {
        CGSize(width: geometry.notchSize.width + 2 * flare, height: geometry.notchSize.height)
    }
}
