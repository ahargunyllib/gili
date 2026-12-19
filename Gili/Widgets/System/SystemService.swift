import Foundation

/// What the System page shows: rates worked out from two reads of `SystemCounters`.
nonisolated struct SystemSnapshot: Equatable, Sendable {
    struct TopProcess: Equatable, Sendable, Identifiable {
        var pid: pid_t
        var name: String
        /// Percent of one core, as Activity Monitor shows it. A busy app can pass 100.
        var cpuPercent: Double
        var id: pid_t { pid }
    }

    /// Each core's load, from 0 to 1.
    var cores: [Double]
    /// The average over every core, from 0 to 1.
    var cpu: Double
    /// From 0 to 1, or nil when the GPU doesn't say.
    var gpu: Double?
    var memoryUsed: UInt64
    var memoryTotal: UInt64
    /// Bytes a second.
    var networkIn: Double
    var networkOut: Double
    var topProcesses: [TopProcess]
}

/// One second of the chart.
nonisolated struct SystemHistoryPoint: Equatable, Sendable {
    var time: Date
    var cpu: Double
    var gpu: Double?
}

/// The math between two reads. Kept apart from the reading so tests can feed it numbers.
nonisolated enum SystemMath {
    /// Each core's busy share of the ticks between two reads.
    static func coreLoads(from old: [SystemCounters.CoreTicks], to new: [SystemCounters.CoreTicks]) -> [Double] {
        guard old.count == new.count else { return new.map { _ in 0 } }
        return zip(old, new).map { old, new in
            // Tick counters are 32-bit and wrap, so subtract with wrapping.
            let busy = Double(new.user &- old.user) + Double(new.system &- old.system) + Double(new.nice &- old.nice)
            let total = busy + Double(new.idle &- old.idle)
            return total > 0 ? min(max(busy / total, 0), 1) : 0
        }
    }

    /// A counter's change a second. A counter that went down (an interface reset) gives 0.
    static func rate(from old: UInt64, to new: UInt64, seconds: Double) -> Double {
        guard new >= old, seconds > 0 else { return 0 }
        return Double(new - old) / seconds
    }

    /// The processes that used the most CPU between two reads, busiest first.
    static func topProcesses(
        from old: [SystemCounters.ProcessTime],
        to new: [SystemCounters.ProcessTime],
        seconds: Double,
        limit: Int = 5
    ) -> [SystemSnapshot.TopProcess] {
        guard seconds > 0 else { return [] }
        let before = Dictionary(old.map { ($0.pid, $0.cpuNanos) }, uniquingKeysWith: { first, _ in first })
        return new.compactMap { process -> SystemSnapshot.TopProcess? in
            // A process that started between the reads has no "before", so it waits a second.
            guard let start = before[process.pid], process.cpuNanos >= start else { return nil }
            let percent = Double(process.cpuNanos - start) / (seconds * 1e9) * 100
            return SystemSnapshot.TopProcess(pid: process.pid, name: process.name, cpuPercent: percent)
        }
        .filter { $0.cpuPercent >= 0.1 }
        .sorted { $0.cpuPercent > $1.cpuPercent }
        .prefix(limit)
        .map { $0 }
    }

    static func snapshot(from old: SystemCounters, to new: SystemCounters) -> SystemSnapshot {
        let seconds = new.time.timeIntervalSince(old.time)
        let cores = coreLoads(from: old.cores, to: new.cores)
        return SystemSnapshot(
            cores: cores,
            cpu: cores.isEmpty ? 0 : cores.reduce(0, +) / Double(cores.count),
            gpu: new.gpuPercent.map { min(max(Double($0) / 100, 0), 1) },
            memoryUsed: new.memoryUsed,
            memoryTotal: new.memoryTotal,
            networkIn: rate(from: old.networkIn, to: new.networkIn, seconds: seconds),
            networkOut: rate(from: old.networkOut, to: new.networkOut, seconds: seconds),
            topProcesses: topProcesses(from: old.processes, to: new.processes, seconds: seconds)
        )
    }

    /// The history with one more point, keeping only the last `limit`.
    static func appending(_ point: SystemHistoryPoint, to history: [SystemHistoryPoint], limit: Int) -> [SystemHistoryPoint] {
        Array((history + [point]).suffix(limit))
    }
}

/// Reads the Mac's counters once a second, only while the System page is open.
@Observable
final class SystemService {
    private(set) var snapshot: SystemSnapshot?
    /// The last 60 seconds, oldest first.
    private(set) var history: [SystemHistoryPoint] = []
    private(set) var disk: (used: UInt64, total: UInt64)?
    private(set) var battery: BatteryReading?

    static let historyLength = 60
    /// Disk space changes slowly, so it is read every 10 seconds.
    static let diskEvery = 10

    private var last: SystemCounters?
    private var reads = 0

    /// Reads once a second until the task is cancelled, which happens when the page goes
    /// away. Each run starts fresh, so the chart never mixes in an old run.
    func run() async {
        last = nil
        reads = 0
        history = []
        snapshot = nil
        while !Task.isCancelled {
            await read()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func read() async {
        let counters = await Task.detached(priority: .utility) { SystemCounters.read() }.value
        guard !Task.isCancelled else { return }
        if reads % Self.diskEvery == 0 {
            disk = await Task.detached(priority: .utility) { SystemCounters.readDisk() }.value
        }
        reads += 1
        battery = BatteryReading.current()
        defer { last = counters }
        guard let last else { return }
        let snapshot = SystemMath.snapshot(from: last, to: counters)
        self.snapshot = snapshot
        history = SystemMath.appending(
            SystemHistoryPoint(time: counters.time, cpu: snapshot.cpu, gpu: snapshot.gpu),
            to: history,
            limit: Self.historyLength
        )
    }
}

extension SystemService {
    /// Made-up readings for render mode.
    func loadSample() {
        let gib: UInt64 = 1 << 30
        snapshot = SystemSnapshot(
            cores: [0.42, 0.35, 0.61, 0.28, 0.12, 0.09, 0.15, 0.07, 0.05, 0.04],
            cpu: 0.22,
            gpu: 0.18,
            memoryUsed: 11 * gib,
            memoryTotal: 16 * gib,
            networkIn: 1_400_000,
            networkOut: 220_000,
            topProcesses: [
                .init(pid: 101, name: "Xcode", cpuPercent: 64),
                .init(pid: 102, name: "Safari", cpuPercent: 18),
                .init(pid: 103, name: "Music", cpuPercent: 6),
            ]
        )
        history = (0..<Self.historyLength).map { second in
            let wave = (sin(Double(second) / 6) + 1) / 2
            return SystemHistoryPoint(time: .now.addingTimeInterval(Double(second - Self.historyLength)), cpu: 0.12 + 0.2 * wave, gpu: 0.08 + 0.15 * (1 - wave))
        }
        disk = (used: 310 * gib, total: 494 * gib)
        battery = BatteryReading(percent: 82, onCharger: false, isCharging: false)
    }
}
