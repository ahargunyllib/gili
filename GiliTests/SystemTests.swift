import Foundation
import Testing
@testable import Gili

struct SystemTests {
    private typealias Ticks = SystemCounters.CoreTicks

    @Test func coreLoadIsBusyTicksOverAllTicks() {
        let old = [Ticks(user: 100, system: 50, idle: 800, nice: 0), Ticks(user: 0, system: 0, idle: 0, nice: 0)]
        let new = [Ticks(user: 160, system: 70, idle: 820, nice: 0), Ticks(user: 0, system: 0, idle: 100, nice: 0)]
        #expect(SystemMath.coreLoads(from: old, to: new) == [0.8, 0])
    }

    @Test func coreTicksThatWrapStillCount() {
        let old = [Ticks(user: .max - 9, system: 0, idle: 0, nice: 0)]
        let new = [Ticks(user: 10, system: 0, idle: 20, nice: 0)]
        #expect(SystemMath.coreLoads(from: old, to: new) == [0.5])
    }

    @Test func coreCountChangeGivesZeros() {
        let new = [Ticks(user: 1, system: 1, idle: 1, nice: 1)]
        #expect(SystemMath.coreLoads(from: [], to: new) == [0])
    }

    @Test func rateIsChangePerSecond() {
        #expect(SystemMath.rate(from: 1000, to: 3000, seconds: 2) == 1000)
        #expect(SystemMath.rate(from: 3000, to: 1000, seconds: 1) == 0)
        #expect(SystemMath.rate(from: 0, to: 10, seconds: 0) == 0)
    }

    @Test func topProcessesAreBusiestFirstAndSkipNewOnes() {
        let second: UInt64 = 1_000_000_000
        let old = [
            SystemCounters.ProcessTime(pid: 1, name: "a", cpuNanos: 0),
            SystemCounters.ProcessTime(pid: 2, name: "b", cpuNanos: 0),
            SystemCounters.ProcessTime(pid: 3, name: "idle", cpuNanos: 5),
        ]
        let new = [
            SystemCounters.ProcessTime(pid: 1, name: "a", cpuNanos: second / 4),
            SystemCounters.ProcessTime(pid: 2, name: "b", cpuNanos: second * 3 / 2),
            SystemCounters.ProcessTime(pid: 3, name: "idle", cpuNanos: 5),
            SystemCounters.ProcessTime(pid: 4, name: "new", cpuNanos: second * 9),
        ]
        let top = SystemMath.topProcesses(from: old, to: new, seconds: 1, limit: 5)
        #expect(top.map(\.name) == ["b", "a"])
        #expect(top.first?.cpuPercent == 150)
    }

    @Test func historyKeepsTheLastSixty() {
        var history: [SystemHistoryPoint] = []
        for second in 0..<75 {
            history = SystemMath.appending(SystemHistoryPoint(time: Date(timeIntervalSince1970: Double(second)), cpu: 0), to: history, limit: 60)
        }
        #expect(history.count == 60)
        #expect(history.first?.time == Date(timeIntervalSince1970: 15))
    }

    /// Reads the real counters: every core, memory within the Mac's total.
    @Test func readsThisMac() {
        let counters = SystemCounters.read()
        #expect(!counters.cores.isEmpty)
        #expect(counters.memoryTotal > 0)
        #expect(counters.memoryUsed <= counters.memoryTotal)
        #expect(!counters.processes.isEmpty)
    }
}
