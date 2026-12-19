import AppKit
import Charts
import SwiftUI

/// CPU, GPU, memory, disk, network and battery, with the busiest apps and a 60-second
/// chart. It reads only while its tab is open.
@Observable
final class SystemWidget: GiliWidget {
    nonisolated let id = "system"
    let title = "System"
    let symbol = "cpu"

    let service = SystemService()
    private let storage: WidgetStorage

    var isEnabled: Bool {
        didSet { storage.set(isEnabled, for: "enabled") }
    }

    init(_ context: WidgetContext) {
        storage = WidgetStorage(widgetID: id)
        isEnabled = storage.bool("enabled", default: true)
    }

    // Nothing runs in the background: the page reads while it shows.
    func start() async {}
    func stop() {}

    func page() -> some View { SystemPage(service: service) }
}

private struct SystemPage: View {
    let service: SystemService

    var body: some View {
        Group {
            if let snapshot = service.snapshot {
                HStack(alignment: .top, spacing: 12) {
                    CPUCard(snapshot: snapshot, history: service.history)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    MetersCard(snapshot: snapshot, disk: service.disk, battery: service.battery)
                        .frame(width: 176)
                    BusiestCard(processes: snapshot.topProcesses)
                        .frame(width: 168)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await service.run() }
    }
}

private struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: CPU

private struct CPUCard: View {
    let snapshot: SystemSnapshot
    let history: [SystemHistoryPoint]

    var body: some View {
        Card(title: "CPU") {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(SystemFormat.percent(snapshot.cpu))
                    .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                if let gpu = snapshot.gpu {
                    Text("GPU \(SystemFormat.percent(gpu))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.purple)
                }
                Spacer(minLength: 0)
            }
            CoreBars(loads: snapshot.cores)
                .frame(height: 26)
            HistoryChart(history: history)
                .frame(maxHeight: .infinity)
        }
    }
}

/// One thin bar per core.
private struct CoreBars: View {
    let loads: [Double]

    var body: some View {
        GeometryReader { proxy in
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(loads.indices, id: \.self) { index in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 1.5).fill(.white.opacity(0.1))
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(.tint)
                            .frame(height: max(2, proxy.size.height * loads[index]))
                    }
                }
            }
        }
        .animation(.easeOut(duration: 0.3), value: loads)
    }
}

/// CPU and GPU over the last 60 seconds.
private struct HistoryChart: View {
    let history: [SystemHistoryPoint]

    var body: some View {
        let end = history.last?.time ?? .now
        Chart {
            ForEach(history, id: \.time) { point in
                AreaMark(x: .value("Time", point.time), y: .value("CPU", point.cpu), series: .value("Series", "CPU"))
                    .foregroundStyle(.tint.opacity(0.18))
                LineMark(x: .value("Time", point.time), y: .value("CPU", point.cpu), series: .value("Series", "CPU"))
                    .foregroundStyle(.tint)
                if let gpu = point.gpu {
                    LineMark(x: .value("Time", point.time), y: .value("GPU", gpu), series: .value("Series", "GPU"))
                        .foregroundStyle(.purple)
                }
            }
        }
        .chartXScale(domain: end.addingTimeInterval(-Double(SystemService.historyLength))...end)
        .chartYScale(domain: 0...1)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: [0, 0.5, 1]) { _ in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
            }
        }
        .chartLegend(.hidden)
    }
}

// MARK: Memory, disk, network, battery

private struct MetersCard: View {
    let snapshot: SystemSnapshot
    let disk: (used: UInt64, total: UInt64)?
    let battery: BatteryReading?

    var body: some View {
        Card(title: "Mac") {
            VStack(alignment: .leading, spacing: 9) {
                Meter(
                    label: "Memory",
                    value: "\(SystemFormat.gigabytes(snapshot.memoryUsed)) of \(SystemFormat.gigabytes(snapshot.memoryTotal))",
                    fraction: SystemFormat.fraction(snapshot.memoryUsed, of: snapshot.memoryTotal)
                )
                if let disk {
                    Meter(
                        label: "Disk",
                        value: "\(SystemFormat.bytes(disk.total - disk.used)) free",
                        fraction: SystemFormat.fraction(disk.used, of: disk.total)
                    )
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Network")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Label(SystemFormat.rate(snapshot.networkIn), systemImage: "arrow.down")
                        Label(SystemFormat.rate(snapshot.networkOut), systemImage: "arrow.up")
                    }
                    .font(.caption.monospacedDigit())
                    .labelStyle(CompactLabelStyle())
                }
                if let battery {
                    Meter(
                        label: "Battery",
                        value: "\(battery.percent)%" + (battery.isCharging ? " · charging" : battery.onCharger ? " · on charger" : ""),
                        fraction: Double(battery.percent) / 100,
                        tint: battery.onCharger ? .green : battery.percent <= 20 ? .red : nil
                    )
                }
            }
        }
    }
}

private struct Meter: View {
    let label: String
    let value: String
    let fraction: Double
    var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(value)
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule()
                        .fill(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.tint))
                        .frame(width: max(4, proxy.size.width * fraction))
                }
            }
            .frame(height: 5)
        }
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.foregroundStyle(.secondary)
            configuration.title
        }
    }
}

// MARK: Busiest apps

private struct BusiestCard: View {
    let processes: [SystemSnapshot.TopProcess]

    var body: some View {
        Card(title: "Busiest") {
            if processes.isEmpty {
                Text("Nothing busy")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 7) {
                ForEach(processes) { process in
                    let app = NSRunningApplication(processIdentifier: process.pid)
                    HStack(spacing: 6) {
                        if let icon = app?.icon {
                            Image(nsImage: icon)
                                .resizable()
                                .frame(width: 16, height: 16)
                        } else {
                            Image(systemName: "gearshape")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(width: 16, height: 16)
                        }
                        Text(app?.localizedName ?? process.name)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(String(format: "%.0f%%", process.cpuPercent))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: Format

enum SystemFormat {
    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    static func fraction(_ part: UInt64, of whole: UInt64) -> Double {
        whole > 0 ? min(Double(part) / Double(whole), 1) : 0
    }

    static func gigabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_073_741_824)
    }

    static func bytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
    }

    /// Bytes a second, like "1.2 MB/s".
    static func rate(_ bytesPerSecond: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }
}

extension SystemWidget {
    func loadSample() { service.loadSample() }
}
