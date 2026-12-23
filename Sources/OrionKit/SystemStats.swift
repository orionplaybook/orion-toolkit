import Darwin
import Foundation
import IOKit

/// The Mac's load, as Activity Monitor shows it. Every figure is optional: one that cannot be
/// read is nil and shown as "—", never guessed.
public struct SystemSnapshot: Sendable, Equatable {
    public enum Pressure: String, Sendable { case normal, warning, critical }

    public var memoryTotal: UInt64
    /// App memory + wired + compressed, as Activity Monitor's "Memory Used".
    public var memoryUsed: UInt64?
    public var memoryAvailable: UInt64? {
        memoryUsed.map { memoryTotal > $0 ? memoryTotal - $0 : 0 }
    }
    public var pressure: Pressure?
    /// 0...1 over all cores; nil on the first sample (it needs two).
    public var cpu: Double?
    /// 0...1, from the graphics driver.
    public var gpu: Double?
    public var swapUsed: UInt64?
    public var swapTotal: UInt64?
    public var thermal: ProcessInfo.ThermalState
    /// The startup disk, as Finder counts it: free includes space macOS can purge when needed.
    public var diskFree: UInt64? = nil
    public var diskTotal: UInt64? = nil
}

/// Takes snapshots; keeps the previous CPU ticks to turn counts into a load.
public final class SystemSampler {
    private var previousTicks: (busy: UInt64, total: UInt64)?

    public init() {}

    public func sample() -> SystemSnapshot {
        let swap = Self.swap()
        let disk = Self.disk()
        return SystemSnapshot(
            memoryTotal: ProcessInfo.processInfo.physicalMemory,
            memoryUsed: Self.memoryUsed(),
            pressure: Self.pressure(),
            cpu: cpuLoad(),
            gpu: Self.gpuLoad(),
            swapUsed: swap?.used,
            swapTotal: swap?.total,
            thermal: ProcessInfo.processInfo.thermalState,
            diskFree: disk?.free,
            diskTotal: disk?.total)
    }

    /// Free and total bytes of the startup disk. A new URL each time: URLs cache resource values.
    static func disk() -> (free: UInt64, total: UInt64)? {
        let values = try? URL(fileURLWithPath: "/").resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage, free >= 0,
              let total = values?.volumeTotalCapacity, total > 0 else { return nil }
        return (UInt64(free), UInt64(total))
    }

    static func memoryUsed() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = UInt64(getpagesize())
        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let app = internalPages > purgeable ? internalPages - purgeable : 0
        return (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    static func pressure() -> SystemSnapshot.Pressure? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
        switch level {
        case 1: return .normal
        case 2: return .warning
        case 4: return .critical
        default: return nil
        }
    }

    static func swap() -> (used: UInt64, total: UInt64)? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        return (usage.xsu_used, usage.xsu_total)
    }

    func cpuLoad() -> Double? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
                == KERN_SUCCESS, let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var busy: UInt64 = 0, total: UInt64 = 0
        for cpu in 0..<Int(cpuCount) {
            let base = cpu * Int(CPU_STATE_MAX)
            let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let system = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            busy += user + system + nice
            total += user + system + nice + idle
        }
        defer { previousTicks = (busy, total) }
        guard let previous = previousTicks, total > previous.total, busy >= previous.busy else { return nil }
        return min(1, Double(busy - previous.busy) / Double(total - previous.total))
    }

    /// The highest "Device Utilization %" the graphics drivers report; no admin rights needed.
    static func gpuLoad() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
                == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let value = IORegistryEntryCreateCFProperty(
                    service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                  let stats = value as? [String: Any],
                  let percent = (stats["Device Utilization %"] as? NSNumber)?.doubleValue
            else { continue }
            best = max(best ?? 0, min(1, max(0, percent / 100)))
        }
        return best
    }
}
