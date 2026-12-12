import AppKit
import SwiftUI

/// Owns the island panel. It puts the panel on the notch, sizes it to the island's mode
/// (notch-sized when closed, so clicks beside the notch reach the menu bar), and opens
/// and closes the island on hover.
final class IslandWindowController {
    private let island: Island
    private let host: WidgetHost
    private let settings: AppSettings
    private let panel = IslandPanel()
    private var geometry: NotchGeometry?
    private var screenObserver: NSObjectProtocol?
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var hoverTask: Task<Void, Never>?
    /// Switches tabs under a resting drag.
    private var springTask: Task<Void, Never>?
    private var springTab: String?
    static let springDelay = Duration.milliseconds(450)
    /// Bumped on every resize, so a delayed shrink from an older mode is skipped.
    private var resizeGeneration = 0

    init(island: Island, host: WidgetHost, settings: AppSettings) {
        self.island = island
        self.host = host
        self.settings = settings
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
        // Local monitors run on the main thread, before the key reaches the page.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleKey(event) ? nil : event
        }
        // Switching to another app, with ⌘Tab for example, takes the keyboard away. Then the
        // island closes, as it does on a click outside. A window of Gili's own, like a file
        // picker that a page opened, keeps it open.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            // The next key window is known only after this notification.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.island.isOpen, self.island.wantsKeyboard, NSApp.keyWindow == nil else { return }
                    self.island.close()
                }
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
        let hosting = IslandHostingView(rootView: IslandView(island: island, host: host, settings: settings, geometry: geometry))
        hosting.onHoverChange = { [weak self] inside in self?.hoverChanged(inside) }
        hosting.onClick = { [weak self] in self?.clicked() }
        hosting.onDragChange = { [weak self] contents in self?.dragChanged(contents) }
        hosting.onFileDrop = { [weak self] urls in self?.dropFiles(urls) ?? false }
        hosting.onFileDragMove = { [weak self] point in self?.fileDragMoved(to: point) }
        hosting.pageTakesDrops = { [weak self] in self?.island.pageTakesDrops ?? false }
        panel.contentView = hosting
        panel.setFrame(frame(for: island.mode, geometry: geometry), display: true)
    }

    // MARK: Hover

    /// How long the mouse must rest on the island before it opens,
    /// so a mouse just passing by doesn't open it.
    private var openDelay: Duration { .milliseconds(Int(settings.openDelay)) }
    /// A short grace period before closing, so a brief slip outside doesn't close it.
    private var closeDelay: Duration { .milliseconds(Int(settings.closeDelay)) }

    private func hoverChanged(_ inside: Bool) {
        hoverTask?.cancel()
        if inside {
            // A pop stays a pop under the mouse, so its button can be clicked.
            guard settings.openTrigger == .hover, !island.isOpen, island.mode != .pop else { return }
            hoverTask = after(openDelay) { $0.openFromPointer() }
        } else if island.isOpen && settings.closesOnLeave && !island.openedFromKeyboard {
            hoverTask = after(closeDelay) { $0.island.close() }
        }
    }

    /// With click to open, a click on the closed or peeking island opens it.
    /// A click on the open island gives it the keyboard, so its keys work.
    private func clicked() {
        if island.isOpen {
            island.takeKeyboard()
            return
        }
        guard settings.openTrigger == .click, island.mode != .pop else { return }
        hoverTask?.cancel()
        openFromPointer()
    }

    /// Opens the island on the tab that Settings asks for, with a trackpad tap if wanted.
    private func openFromPointer() {
        openOnFirstTab(keyboard: false)
        if settings.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }

    private func openOnFirstTab(keyboard: Bool) {
        switch settings.firstTab {
        case .last:
            island.open(keyboard: keyboard)
        case .first:
            island.open(tab: host.tabWidgets.first?.id, keyboard: keyboard)
        case .live:
            let live = island.activeCandidate?.widgetID
            island.open(tab: live.flatMap { id in host.tabWidgets.contains { $0.id == id } ? id : nil }, keyboard: keyboard)
        }
    }

    // MARK: Keyboard shortcut and keys

    /// The island shortcut: opens the island with the keyboard, or closes it. On an island
    /// that the mouse opened, it takes the keyboard instead.
    func toggleFromKeyboard() {
        hoverTask?.cancel()
        if !island.isOpen {
            openOnFirstTab(keyboard: true)
        } else if !island.wantsKeyboard {
            island.open(keyboard: true)
        } else {
            island.close()
        }
    }

    /// Runs the island's command for a key press. Returns false to let the page have it.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard island.isOpen, let command = IslandCommand.of(
            keyCode: Int(event.keyCode),
            flags: event.modifierFlags,
            characters: event.characters,
            editingText: panel.firstResponder is NSTextView
        ) else { return false }

        let tabs = host.tabWidgets
        let ids = tabs.map(\.id)
        let selected = tabs.first { $0.id == island.selectedTab } ?? tabs.first
        switch command {
        case .close:
            if island.showsKeyList {
                island.showsKeyList = false
            } else {
                island.close()
            }
        case .nextTab, .previousTab:
            island.selectedTab = IslandCommand.neighbor(of: selected?.id, by: command == .nextTab ? 1 : -1, in: ids)
        case .tab(let index):
            guard ids.indices.contains(index) else { return true }
            island.selectedTab = ids[index]
        case .lastTab:
            island.selectedTab = ids.last
        case .settings:
            island.showSettings(selected?.id)
        case .toggleKeyList:
            island.showsKeyList.toggle()
        case .page(let key):
            guard !island.showsKeyList, let match = selected?.keyCommands.first(where: { $0.key == key }) else { return false }
            match.perform()
        }
        return true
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
            hoverTask = after(closeDelay) { $0.island.close() }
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
            _ = settings.layout
            _ = island.peekHasBelow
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
            try? await Task.sleep(for: self?.settings.motion.duration ?? .milliseconds(450))
            guard let self, self.resizeGeneration == generation else { return }
            self.panel.setFrame(target, display: true)
            self.releaseKeyboard()
        }
    }

    private func frame(for mode: IslandMode, geometry: NotchGeometry) -> CGRect {
        geometry.hangingFrame(size: IslandMetrics.size(
            for: mode,
            geometry: geometry,
            layout: settings.layout,
            peekBelow: island.peekHasBelow
        ))
    }
}
