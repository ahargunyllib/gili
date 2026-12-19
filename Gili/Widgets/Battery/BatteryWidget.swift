import SwiftUI

/// Pops for the Mac's battery (20%, 10%, charger plugged in), for AirPods connecting, and
/// for the output volume.
@Observable
final class BatteryWidget: GiliWidget {
    nonisolated let id = "battery"
    let title = "Battery"
    let symbol = "battery.75percent"

    let monitor: BatteryMonitor
    let volume: VolumeMonitor
    private let storage: WidgetStorage
    private var isRunning = false

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    /// A pop with a level bar when the volume changes or is muted.
    var popsVolume: Bool {
        didSet {
            storage.set(popsVolume, for: "popsVolume")
            updateVolume()
        }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
        popsVolume = storage.bool("popsVolume", default: true)
        monitor = BatteryMonitor(island: context.island)
        volume = VolumeMonitor(island: context.island)
    }

    func start() async {
        isRunning = true
        monitor.start()
        updateVolume()
    }

    func stop() {
        isRunning = false
        monitor.stop()
        updateVolume()
    }

    private func updateVolume() {
        if isRunning && popsVolume { volume.start() } else { volume.stop() }
    }

    func settings() -> some View {
        Toggle(isOn: Binding(get: { self.popsVolume }, set: { self.popsVolume = $0 })) {
            Text("Volume pop")
            Text("A level bar when the volume changes or is muted.")
        }
    }

    func page() -> some View { BatteryPage(monitor: monitor) }
}

private struct BatteryPage: View {
    let monitor: BatteryMonitor

    var body: some View {
        if let reading = monitor.reading {
            HStack(spacing: 28) {
                ZStack {
                    Circle().stroke(.white.opacity(0.15), lineWidth: 10)
                    Circle()
                        .trim(from: 0, to: Double(reading.percent) / 100)
                        .stroke(tint(reading), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 2) {
                        Text("\(reading.percent)%")
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(reading.isCharging ? "Charging" : reading.onCharger ? "On charger" : "On battery")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 130, height: 130)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Headphones")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if monitor.headphones.isEmpty {
                        Text("None connected")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(monitor.headphones, id: \.self) { name in
                        Label(name, systemImage: "airpods")
                    }
                    Text("Pops at 20% and 10%, when the charger is plugged in, and when headphones connect.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            WidgetUnavailableView(title: "No battery", message: "This Mac has no internal battery.", symbol: "battery.0percent")
        }
    }

    private func tint(_ reading: BatteryReading) -> Color {
        if reading.onCharger { return .green }
        return reading.percent <= 20 ? .red : .white
    }
}
