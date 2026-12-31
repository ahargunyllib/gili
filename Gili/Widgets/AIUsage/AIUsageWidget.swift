import SwiftUI

/// AI spend and limits: one card per source.
@Observable
final class AIUsageWidget: GiliWidget {
    nonisolated static let widgetID = "aiusage"
    nonisolated let id = AIUsageWidget.widgetID
    let title = "AI"
    let symbol = "sparkles"

    let service: AIUsageService
    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        service = AIUsageService(storage: storage, island: context.island)
    }

    func start() async { service.start() }
    func stop() { service.stop() }

    var keyCommands: [KeyCommand] {
        let service = service
        return [KeyCommand(.command("r"), "Refresh every card") { service.refreshNow() }]
    }

    func page() -> some View { AIUsagePage(service: service) }
    func settings() -> some View { AIUsageSettings(service: service) }
}

extension AIUsageWidget {
    func loadSample() { service.loadSample() }
}
