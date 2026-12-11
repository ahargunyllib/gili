import AppKit
import SwiftUI

/// Owns the island panel: puts it on the notch and keeps it there when screens change.
final class IslandWindowController {
    private let panel = IslandPanel()
    private var geometry: NotchGeometry?
    private var screenObserver: NSObjectProtocol?

    init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
    }

    func show() {
        layout()
        panel.orderFrontRegardless()
    }

    private func layout() {
        guard let geometry = NotchGeometry.current() else { return }
        self.geometry = geometry
        let size = IslandMetrics.closedSize(for: geometry)
        let hosting = NSHostingView(rootView: IslandView(geometry: geometry))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setFrame(geometry.hangingFrame(size: size), display: true)
    }
}
