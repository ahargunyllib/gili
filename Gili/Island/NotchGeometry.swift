import AppKit

/// Where the notch is, read from the screen. Sizes are never hard-coded.
struct NotchGeometry: Equatable {
    /// The frame of the screen with the notch, in global screen coordinates.
    var screenFrame: CGRect
    /// The notch's frame, in global screen coordinates.
    var notchFrame: CGRect

    var notchSize: CGSize { notchFrame.size }

    /// The built-in screen's notch. Without a notched screen (not a target, see PRODUCT.md),
    /// it falls back to a notch-sized area at the top centre of the main screen.
    static func current() -> NotchGeometry? {
        if let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let frame = screen.frame
            let height = screen.safeAreaInsets.top
            let notch = CGRect(
                x: frame.minX + left.width,
                y: frame.maxY - height,
                width: frame.width - left.width - right.width,
                height: height
            )
            return NotchGeometry(screenFrame: frame, notchFrame: notch)
        }
        guard let screen = NSScreen.main else { return nil }
        let frame = screen.frame
        let height = NSStatusBar.system.thickness
        let notch = CGRect(x: frame.midX - 90, y: frame.maxY - height, width: 180, height: height)
        return NotchGeometry(screenFrame: frame, notchFrame: notch)
    }

    /// A frame of `size`, hanging from the top edge of the screen and centred on the notch.
    func hangingFrame(size: CGSize) -> CGRect {
        CGRect(
            x: (notchFrame.midX - size.width / 2).rounded(),
            y: screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }
}
