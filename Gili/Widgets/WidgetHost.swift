import Foundation

/// Holds the registered widgets, and starts and stops them to match their on/off switch.
@Observable
final class WidgetHost {
    let widgets: [any GiliWidget]
    private var running: Set<String> = []

    init(widgets: [any GiliWidget]) {
        self.widgets = widgets
    }

    /// The widgets that are switched on, in tab order.
    var enabledWidgets: [any GiliWidget] {
        widgets.filter { $0.isEnabled }
    }

    func widget(id: String) -> (any GiliWidget)? {
        widgets.first { $0.id == id }
    }

    /// The peeks that enabled widgets want to show now.
    var peekCandidates: [PeekCandidate] {
        enabledWidgets.compactMap { widget in
            widget.peek.map { PeekCandidate(priority: widget.peekPriority, content: $0) }
        }
    }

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
