import CoreGraphics
import Darwin
import SwiftUI

/// Answers one question: is the screen being shared or recorded right now?
/// `Island` asks it, so a fake can stand in for tests and render mode.
protocol ScreenCaptureProbe {
    func isScreenCaptured() -> Bool
}

/// Asks the window server whether any process holds a capture stream on the screen: a Meet,
/// Zoom or Teams share, a QuickTime or `screencapture` recording, OBS, or macOS Screen Sharing.
///
/// macOS has no public API for this. `UIScreen.isCaptured` and SwiftUI's `isSceneCaptured` are
/// iOS only, and ScreenCaptureKit's picker observer only hears about the app's own picker. The
/// window server's own flag, `SLSIsScreenWatcherPresent` (`CGSIsScreenWatcherPresent` before
/// SkyLight), is the one signal that covers every capture. It is private, so it is looked up at
/// run time instead of linked: when a later macOS drops it, Gili falls back to the public session
/// dictionary, which still reports macOS Screen Sharing but not an app's own capture.
/// The call only reads a flag. It asks for no permission and starts no capture.
struct WindowServerCaptureProbe: ScreenCaptureProbe {
    private typealias WatcherPresent = @convention(c) () -> Bool

    private static let watcherPresent: WatcherPresent? = {
        // RTLD_DEFAULT: search every loaded image. AppKit has loaded SkyLight already.
        let everyImage = UnsafeMutableRawPointer(bitPattern: -2)
        for name in ["SLSIsScreenWatcherPresent", "CGSIsScreenWatcherPresent"] {
            if let address = dlsym(everyImage, name) {
                return unsafeBitCast(address, to: WatcherPresent.self)
            }
        }
        return nil
    }()

    func isScreenCaptured() -> Bool {
        if let watcherPresent = Self.watcherPresent { return watcherPresent() }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsShared"] as? Bool ?? false
    }
}

/// A probe with a fixed answer, for render mode.
struct FixedCaptureProbe: ScreenCaptureProbe {
    var captured: Bool

    func isScreenCaptured() -> Bool { captured }
}

// MARK: Blur

extension EnvironmentValues {
    /// True while privacy mode hides names and money: the screen is shared and the setting is on.
    @Entry var blursPrivate = false
}

extension View {
    /// Blurs this view while `blursPrivate` is on and `isPrivate` is true, like an account's
    /// email or a dollar amount. The view keeps its size, so nothing around it moves.
    func privateValue(_ isPrivate: Bool = true) -> some View {
        modifier(PrivateValue(isPrivate: isPrivate))
    }
}

private struct PrivateValue: ViewModifier {
    let isPrivate: Bool
    @Environment(\.blursPrivate) private var blurs

    func body(content: Content) -> some View {
        if isPrivate && blurs {
            // Flattened first, so the blur draws in render mode's pictures too, and stays
            // inside the view's frame.
            content
                .blur(radius: 6)
                .drawingGroup()
                .accessibilityHidden(true)
        } else {
            content
        }
    }
}
