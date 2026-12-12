import AppKit
import SwiftUI

/// Owns the island panel. It puts the panel on the notch, sizes it to the island's mode
/// (notch-sized when closed, so clicks beside the notch reach the menu bar), and opens
/// and closes the island on hover.
final class IslandWindowController {
    /// How long the mouse must rest on the island before it opens,
    /// so a mouse just passing by doesn't open it.
    static let openDelay = Duration.milliseconds(120)
    /// A short grace period before closing, so a brief slip outside doesn't close it.
    static let closeDelay = Duration.milliseconds(150)

    private let island: Island
    private let host: WidgetHost
    private let panel = IslandPanel()
    private var geometry: NotchGeometry?
    private var screenObserver: NSObjectProtocol?
    private var clickMonitor: Any?
    private var hoverTask: Task<Void, Never>?
    /// Switches tabs under a resting drag.
    private var springTask: Task<Void, Never>?
    private var springTab: String?
    static let springDelay = Duration.milliseconds(450)
    /// Bumped on every resize, so a delayed shrink from an older mode is skipped.
    private var resizeGeneration = 0

    init(island: Island, host: WidgetHost) {
        self.island = island
        self.host = host
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
        // A click in any other app closes the open island.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.island.isOpen else { return }
                self.hoverTask?.cancel()
                self.island.close()
            }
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
        let hosting = IslandHostingView(rootView: IslandView(island: island, host: host, geometry: geometry))
        hosting.onHoverChange = { [weak self] inside in self?.hoverChanged(inside) }
        hosting.onDragChange = { [weak self] contents in self?.dragChanged(contents) }
        hosting.onFileDrop = { [weak self] urls in self?.dropFiles(urls) ?? false }
        hosting.onFileDragMove = { [weak self] point in self?.fileDragMoved(to: point) }
        hosting.pageTakesDrops = { [weak self] in self?.island.pageTakesDrops ?? false }
        panel.contentView = hosting
        panel.setFrame(frame(for: island.mode, geometry: geometry), display: true)
    }

    // MARK: Hover

    private func hoverChanged(_ inside: Bool) {
        hoverTask?.cancel()
        if inside {
            // A pop stays a pop under the mouse, so its button can be clicked.
            guard !island.isOpen, island.mode != .pop else { return }
            hoverTask = after(Self.openDelay) { $0.island.open() }
        } else if island.isOpen {
            hoverTask = after(Self.closeDelay) { $0.island.close() }
        }
    }

    // MARK: File drops

    /// A file dragged over the closed island opens it on the drop target's tab, and a web
    /// link opens it on the tab that takes links. Over the open island, it stays on the
    /// tab that is showing.
    private func dragChanged(_ contents: DragContents?) {
        hoverTask?.cancel()
        springTask?.cancel()
        springTab = nil
        if let contents {
            guard !island.isOpen else { return }
            switch contents {
            case .files:
                if let target = island.fileDropTarget { island.open(tab: target.tab) }
            case .link:
                if let tab = island.linkDropTab { island.open(tab: tab) }
            }
        } else if island.isOpen {
            hoverTask = after(Self.closeDelay) { $0.island.close() }
        }
    }

    /// A drag that rests on a tab switches to it, so files can reach any tab's page.
    private func fileDragMoved(to point: CGPoint) {
        guard island.isOpen else { return }
        let tab = island.tab(at: point)
        guard tab != springTab else { return }
        springTab = tab
        springTask?.cancel()
        guard let tab, tab != island.selectedTab else { return }
        springTask = after(Self.springDelay) { $0.island.selectedTab = tab }
    }

    private func dropFiles(_ urls: [URL]) -> Bool {
        guard let target = island.fileDropTarget, !urls.isEmpty else { return false }
        target.accept(urls)
        island.open(tab: target.tab)
        return true
    }

    private func after(_ delay: Duration, _ action: @escaping (IslandWindowController) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    // MARK: Size

    private func observeMode() {
        withObservationTracking {
            _ = island.mode
            _ = island.wantsKeyboard
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.resize()
                self?.updateKeyboard()
                self?.observeMode()
            }
        }
    }

    // MARK: Keyboard

    /// Makes the panel key while the open island wants typing. The panel doesn't activate
    /// Gili, so the app in front stays in front.
    private func updateKeyboard() {
        if island.isOpen && island.wantsKeyboard && !panel.isKeyWindow {
            panel.makeKey()
        }
    }

    /// Hands the keyboard back to the app in front once the island has closed.
    /// The panel can't just resign key, so it is ordered out and straight back in.
    /// Closed, it is black on the black notch, so this doesn't show.
    private func releaseKeyboard() {
        guard !island.isOpen, panel.isKeyWindow else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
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

        guard union != target else {
            releaseKeyboard()
            return
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, self.resizeGeneration == generation else { return }
            self.panel.setFrame(target, display: true)
            self.releaseKeyboard()
        }
    }

    private func frame(for mode: IslandMode, geometry: NotchGeometry) -> CGRect {
        geometry.hangingFrame(size: IslandMetrics.size(for: mode, geometry: geometry))
    }
}
