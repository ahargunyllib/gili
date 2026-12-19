import AppKit
import Darwin
import IOKit

/// One raw read of macOS's own counters. Two reads a second apart give the rates.
/// Everything here works without a helper or admin rights.
nonisolated struct SystemCounters: Sendable {
    /// CPU ticks for one core since boot.
    struct CoreTicks: Equatable, Sendable {
        var user: UInt32
        var system: UInt32
        var idle: UInt32
        var nice: UInt32
    }

    /// CPU time one process has used since it started.
    struct ProcessTime: Sendable {
        var pid: pid_t
        var name: String
        /// Nanoseconds of CPU, user and system together.
        var cpuNanos: UInt64
    }

    var time: Date
    var cores: [CoreTicks]
    /// The GPU's own busy figure, from 0 to 100, or nil if it can't be read.
    var gpuPercent: Int?
    var memoryUsed: UInt64
    var memoryTotal: UInt64
    /// Bytes in and out since boot, on Wi-Fi and Ethernet (`en*`).
    var networkIn: UInt64
    var networkOut: UInt64
    var processes: [ProcessTime]

    /// Reads every counter now. It takes a few milliseconds, so call it off the main thread.
    static func read() -> SystemCounters {
        let memory = readMemory()
        let network = readNetwork()
        return SystemCounters(
            time: .now,
            cores: readCores(),
            gpuPercent: readGPU(),
            memoryUsed: memory.used,
            memoryTotal: memory.total,
            networkIn: network.in,
            networkOut: network.out,
            processes: readProcesses()
        )
    }

    // MARK: CPU

    static func readCores() -> [CoreTicks] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        let states = Int(CPU_STATE_MAX)
        return (0..<Int(count)).map { core in
            func tick(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[core * states + Int(state)]) }
            return CoreTicks(user: tick(CPU_STATE_USER), system: tick(CPU_STATE_SYSTEM), idle: tick(CPU_STATE_IDLE), nice: tick(CPU_STATE_NICE))
        }
    }

    // MARK: GPU

    /// The "Device Utilization %" that the GPU driver publishes in the IORegistry.
    static func readGPU() -> Int? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
                let percent = stats["Device Utilization %"] as? Int else { continue }
            return percent
        }
        return nil
    }

    // MARK: Memory

    /// Memory used the way Activity Monitor counts it: app memory, wired and compressed.
    static func readMemory() -> (used: UInt64, total: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, total) }
        let page = UInt64(getpagesize())
        let app = UInt64(stats.internal_page_count) - min(UInt64(stats.purgeable_count), UInt64(stats.internal_page_count))
        let used = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        return (min(used, total), total)
    }

    // MARK: Network

    /// 64-bit byte counts per interface, from the routing table's interface list.
    static func readNetwork() -> (in: UInt64, out: UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return (0, 0) }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return (0, 0) }
        var bytesIn: UInt64 = 0
        var bytesOut: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if interfaceName(info.ifm_index).hasPrefix("en") {
                        bytesIn &+= info.ifm_data.ifi_ibytes
                        bytesOut &+= info.ifm_data.ifi_obytes
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (bytesIn, bytesOut)
    }

    private static func interfaceName(_ index: UInt16) -> String {
        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        guard if_indextoname(UInt32(index), &name) != nil else { return "" }
        return string(from: name)
    }

    // MARK: Processes

    /// CPU time for every process that this user can read. Other users' processes, like
    /// the system's own, need admin rights, so they are skipped.
    static func readProcesses() -> [ProcessTime] {
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [pid_t](repeating: 0, count: capacity)
        let found = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride)))
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        var result: [ProcessTime] = []
        result.reserveCapacity(found)
        for pid in pids.prefix(max(found, 0)) where pid > 0 {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.stride)
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            let ticks = info.pti_total_user &+ info.pti_total_system
            let nanos = ticks * UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
            result.append(ProcessTime(pid: pid, name: processName(pid), cpuNanos: nanos))
        }
        return result
    }

    private static func processName(_ pid: pid_t) -> String {
        var name = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &name, UInt32(name.count)) > 0 else { return "pid \(pid)" }
        return string(from: name)
    }

    /// A C string buffer as a Swift string, up to its first null.
    private static func string(from buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    // MARK: Disk

    /// Space on the startup disk, the way Finder shows it: available counts purgeable space.
    static func readDisk() -> (used: UInt64, total: UInt64)? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(filePath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0,
              let available = values.volumeAvailableCapacityForImportantUsage else { return nil }
        let used = max(Int64(total) - available, 0)
        return (UInt64(used), UInt64(total))
    }
}
