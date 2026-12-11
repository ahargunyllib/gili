import AppKit
import SwiftUI

/// Owns the island panel. It puts the panel on the notch, and sizes it to the island's
/// mode: notch-sized when closed, so clicks beside the notch reach the menu bar.
final class IslandWindowController {
    private let island: Island
    private let panel = IslandPanel()
    private var geometry: NotchGeometry?
    private var screenObserver: NSObjectProtocol?
    /// Bumped on every resize, so a delayed shrink from an older mode is skipped.
    private var resizeGeneration = 0

    init(island: Island) {
        self.island = island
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
        observeMode()
        panel.orderFrontRegardless()
    }

    private func layout() {
        guard let geometry = NotchGeometry.current() else { return }
        self.geometry = geometry
        let hosting = NSHostingView(rootView: IslandView(island: island, geometry: geometry))
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setFrame(frame(for: island.mode, geometry: geometry), display: true)
    }

    private func observeMode() {
        withObservationTracking {
            _ = island.mode
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.resize()
                self?.observeMode()
            }
        }
    }

    /// Grows the panel at once, so the spring animation has room. Shrinks it only after
    /// the animation ends, so the island never gets clipped on the way down.
    private func resize() {
        guard let geometry else { return }
        let target = frame(for: island.mode, geometry: geometry)
        let current = panel.frame
        resizeGeneration += 1
        let generation = resizeGeneration

        let union = geometry.hangingFrame(size: CGSize(
            width: max(target.width, current.width),
            height: max(target.height, current.height)
        ))
        panel.setFrame(union, display: true)

        guard union != target else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, self.resizeGeneration == generation else { return }
            self.panel.setFrame(target, display: true)
        }
    }

    private func frame(for mode: IslandMode, geometry: NotchGeometry) -> CGRect {
        geometry.hangingFrame(size: IslandMetrics.size(for: mode, geometry: geometry))
    }
}
