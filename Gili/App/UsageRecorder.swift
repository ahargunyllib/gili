import AppKit

/// Watches the island and turns what it shows into usage: opens, time on each tab,
/// time each peek shows, and pops. Widgets count their own feature uses with `Usage.record`.
final class UsageRecorder {
    private struct State: Equatable {
        var isOpen = false
        var tab: String?
        var peek: String?
        var pop: Pop.ID?
        var popSource: String?
    }

    private let island: Island
    private let host: WidgetHost
    private let log: UsageLog
    private var state = State()
    private var since = Date.now
    /// True while the screens sleep, so the time doesn't count.
    private var asleep = false
    private var observers: [NSObjectProtocol] = []
    private var flushTimer: Timer?

    init(island: Island, host: WidgetHost, log: UsageLog) {
        self.island = island
        self.host = host
        self.log = log
    }

    func start() {
        state = current()
        since = .now
        observe()
        island.onPopAction = { [weak self] pop in
            guard let source = pop.source else { return }
            self?.log.popActionPressed(source)
        }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flush()
                self?.asleep = true
            }
        })
        observers.append(center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.asleep = false
                self?.since = .now
            }
        })
        // Long peeks and long looks get counted even when nothing changes.
        flushTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    /// Counts the time up to now. Called on quit too.
    func flush() {
        let now = Date.now
        let seconds = now.timeIntervalSince(since)
        since = now
        guard !asleep, seconds > 0 else { return }
        if state.isOpen {
            log.addOpenTime(seconds)
            if let tab = state.tab { log.addTabTime(tab, seconds) }
        } else if let peek = state.peek {
            log.addPeekTime(peek, seconds)
        }
    }

    private func observe() {
        withObservationTracking {
            _ = current()
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.changed()
                self?.observe()
            }
        }
    }

    private func changed() {
        let new = current()
        guard new != state else { return }
        flush()
        if new.isOpen && !state.isOpen { log.islandOpened() }
        if new.isOpen, let tab = new.tab, !state.isOpen || tab != state.tab { log.tabViewed(tab) }
        if let pop = new.pop, pop != state.pop, let source = new.popSource { log.popShown(source) }
        state = new
    }

    private func current() -> State {
        let tabs = host.tabWidgets
        let tab = (tabs.first { $0.id == island.selectedTab } ?? tabs.first)?.id
        return State(
            isOpen: island.isOpen,
            tab: island.isOpen ? tab : nil,
            peek: island.mode == .peek ? island.activeCandidate?.widgetID : nil,
            pop: island.currentPop?.id,
            popSource: island.currentPop?.source
        )
    }
}
