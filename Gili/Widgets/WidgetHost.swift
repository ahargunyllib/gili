import Foundation

/// Holds the registered widgets in tab order, and starts and stops them to match their
/// on/off switch. It also keeps the owner's tab order and the tabs they hid.
@Observable
final class WidgetHost {
    /// Every widget, in the owner's tab order.
    private(set) var widgets: [any GiliWidget]
    /// Widgets that run but have no tab. Their peeks and pops still show.
    private(set) var hiddenTabs: Set<String>

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let registryOrder: [String]
    private var running: Set<String> = []

    static let orderKey = "app.tabOrder"
    static let hiddenKey = "app.hiddenTabs"

    init(widgets: [any GiliWidget], defaults: UserDefaults = RuntimeEnvironment.defaults) {
        self.defaults = defaults
        registryOrder = widgets.map(\.id)
        self.widgets = Self.ordered(widgets, by: defaults.stringArray(forKey: Self.orderKey) ?? [])
        hiddenTabs = Set(defaults.stringArray(forKey: Self.hiddenKey) ?? [])
    }

    /// Saved ids first, in their saved order. Widgets the saved order doesn't know,
    /// like a newly added one, follow in registry order.
    static func ordered(_ widgets: [any GiliWidget], by saved: [String]) -> [any GiliWidget] {
        let rank = Dictionary(saved.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let known = widgets.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        return known + widgets.filter { rank[$0.id] == nil }
    }

    /// The widgets that are switched on, in tab order.
    var enabledWidgets: [any GiliWidget] {
        widgets.filter { $0.isEnabled }
    }

    /// The widgets with a tab in the open island: switched on and not hidden.
    var tabWidgets: [any GiliWidget] {
        enabledWidgets.filter { !hiddenTabs.contains($0.id) }
    }

    func widget(id: String) -> (any GiliWidget)? {
        widgets.first { $0.id == id }
    }

    /// The peeks that enabled widgets want to show now.
    var peekCandidates: [PeekCandidate] {
        enabledWidgets.compactMap { widget in
            widget.peek.map { PeekCandidate(priority: widget.peekPriority, content: $0, widgetID: widget.id) }
        }
    }

    // MARK: Tabs

    func showsTab(_ id: String) -> Bool { !hiddenTabs.contains(id) }

    func setShowsTab(_ shows: Bool, for id: String) {
        if shows { hiddenTabs.remove(id) } else { hiddenTabs.insert(id) }
        defaults.set(hiddenTabs.sorted(), forKey: Self.hiddenKey)
    }

    /// Moves widgets in the full list, as a SwiftUI `List` reorder does.
    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        widgets.move(fromOffsets: source, toOffset: destination)
        saveOrder()
    }

    /// Moves a tab to `index` among the tabs that show. Hidden and switched-off widgets
    /// keep their place around it.
    func moveTab(_ id: String, toTabIndex index: Int) {
        var tabs = tabWidgets.map(\.id)
        guard let from = tabs.firstIndex(of: id) else { return }
        let index = min(max(index, 0), tabs.count - 1)
        guard from != index else { return }
        tabs.remove(at: from)
        tabs.insert(id, at: index)
        // The tab goes in front of the tab that now follows it, or after the one before it.
        var all = widgets
        guard let moving = all.firstIndex(where: { $0.id == id }) else { return }
        let widget = all.remove(at: moving)
        if index + 1 < tabs.count, let next = all.firstIndex(where: { $0.id == tabs[index + 1] }) {
            all.insert(widget, at: next)
        } else if let previous = all.firstIndex(where: { $0.id == tabs[index - 1] }) {
            all.insert(widget, at: previous + 1)
        }
        widgets = all
        saveOrder()
    }

    /// Moves a tab one place to the left (-1) or right (+1).
    func moveTab(_ id: String, by offset: Int) {
        guard let index = tabWidgets.firstIndex(where: { $0.id == id }) else { return }
        moveTab(id, toTabIndex: index + offset)
    }

    /// Back to the order in `WidgetRegistry`.
    func resetOrder() {
        widgets = Self.ordered(widgets, by: registryOrder)
        defaults.removeObject(forKey: Self.orderKey)
    }

    var isDefaultOrder: Bool { widgets.map(\.id) == registryOrder }

    private func saveOrder() {
        defaults.set(widgets.map(\.id), forKey: Self.orderKey)
    }

    // MARK: Running

    /// Starts every enabled widget that isn't running yet.
    func startEnabled() {
        for widget in enabledWidgets where !running.contains(widget.id) {
            start(widget)
        }
    }

    func setEnabled(_ enabled: Bool, for widget: any GiliWidget) {
        guard widget.isEnabled != enabled else { return }
        widget.isEnabled = enabled
        if enabled {
            start(widget)
        } else {
            stop(widget)
        }
    }

    /// Stops every running widget, then starts the enabled ones again.
    func reload() {
        for widget in widgets where running.contains(widget.id) {
            stop(widget)
        }
        startEnabled()
    }

    private func start(_ widget: any GiliWidget) {
        running.insert(widget.id)
        Task { await widget.start() }
    }

    private func stop(_ widget: any GiliWidget) {
        running.remove(widget.id)
        widget.stop()
    }
}
