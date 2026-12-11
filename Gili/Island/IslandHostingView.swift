import AppKit
import SwiftUI

/// Hosts the island's SwiftUI view and reports when the mouse enters or leaves it,
/// through an `NSTrackingArea` that follows the window as it resizes.
final class IslandHostingView: NSHostingView<IslandView> {
    var onHoverChange: (Bool) -> Void = { _ in }

    required init(rootView: IslandView) {
        super.init(rootView: rootView)
        sizingOptions = []
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChange(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChange(false)
    }

    /// Lets the first click act at once, without first activating the app.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
