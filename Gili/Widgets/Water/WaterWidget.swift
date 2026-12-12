import SwiftUI

/// Reminds me to drink, and logs a glass from the pop.
@Observable
final class WaterWidget: GiliWidget {
    nonisolated let id = "water"
    let title = "Water"
    let symbol = "drop.fill"

    let service: WaterService
    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        service = WaterService(storage: storage, island: context.island)
    }

    func start() async { service.start() }
    func stop() { service.stop() }

    var keyCommands: [KeyCommand] {
        let service = service
        return [
            KeyCommand(.return, "+1 glass") { service.addGlass() },
            KeyCommand(.delete, "−1 glass") { service.removeGlass() },
        ]
    }

    func page() -> some View { WaterPage(service: service) }
    func settings() -> some View { WaterSettings(service: service) }
}

private struct WaterPage: View {
    let service: WaterService

    var body: some View {
        HStack(spacing: 28) {
            ZStack {
                Circle().stroke(.white.opacity(0.15), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: min(1, Double(service.todayGlasses) / Double(service.goalGlasses)))
                    .stroke(.cyan, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(service.todayGlasses)/\(service.goalGlasses)")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("\(service.todayGlasses * service.glassML) ml")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 130, height: 130)
            .animation(.smooth, value: service.todayGlasses)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button("+1 glass") { service.addGlass() }
                        .buttonStyle(.islandProminent)
                        .tint(.cyan)
                    Button("Undo") { service.removeGlass() }
                        .disabled(service.todayGlasses == 0)
                }
                WeekBars(history: service.history, goal: service.goalGlasses)
                if let next = service.nextReminder {
                    Text("Next reminder \(next, format: .dateTime.hour().minute())")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { service.refresh() }
    }
}

private struct WeekBars: View {
    let history: [(date: Date, glasses: Int)]
    let goal: Int

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(history, id: \.date) { day in
                VStack(spacing: 4) {
                    Capsule()
                        .fill(day.glasses >= goal ? Color.cyan : Color.white.opacity(0.35))
                        .frame(width: 14, height: max(4, 60 * min(1, Double(day.glasses) / Double(goal))))
                    Text(day.date, format: .dateTime.weekday(.narrow))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(height: 80, alignment: .bottom)
    }
}

private struct WaterSettings: View {
    @Bindable var service: WaterService

    var body: some View {
        Stepper("Daily goal: \(service.goalML) ml", value: $service.goalML, in: 500...5000, step: 250)
        Stepper("Glass: \(service.glassML) ml", value: $service.glassML, in: 100...1000, step: 50)
        Stepper("Remind every \(service.intervalMinutes) min", value: $service.intervalMinutes, in: 15...240, step: 15)
        Picker("Start at", selection: $service.activeStartHour) {
            ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
        }
        Picker("Stop at", selection: $service.activeEndHour) {
            ForEach(1..<25, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
        }
    }
}
