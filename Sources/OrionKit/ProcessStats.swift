import Darwin
import Foundation

/// One process's load, as Activity Monitor shows it: the memory footprint and CPU, where 1.0 is
/// one core fully busy (so it can go above 1 on several cores).
public struct ProcessSnapshot: Sendable, Equatable {
    public let pid: Int32
    public let footprint: UInt64
    /// nil on the first sample of a process (it needs two).
    public let cpu: Double?
    /// When the process started.
    public let started: Date?
}

/// Samples processes by id; keeps the previous CPU time of each to turn it into a load.
public final class ProcessSampler {
    private var previous: [Int32: (cpuNanos: UInt64, at: UInt64, started: Date?)] = [:]
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    public init() {}

    /// nil when the process is gone or not readable.
    public func sample(pid: Int32) -> ProcessSnapshot? {
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard ok == 0 else { previous[pid] = nil; return nil }
        // rusage times are in mach absolute time units.
        let tb = Self.timebase
        let cpuNanos = (info.ri_user_time + info.ri_system_time) * UInt64(tb.numer) / UInt64(tb.denom)
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let started = Self.started(pid)
        var cpu: Double?
        // Same id and same start time: the same process. Otherwise the id was reused.
        if let p = previous[pid], p.started == started, now > p.at, cpuNanos >= p.cpuNanos {
            cpu = Double(cpuNanos - p.cpuNanos) / Double(now - p.at)
        }
        previous[pid] = (cpuNanos, now, started)
        return ProcessSnapshot(pid: pid, footprint: info.ri_phys_footprint, cpu: cpu, started: started)
    }

    /// A process and everything it started, added up: engines such as LM Studio keep their
    /// models in child processes, and the model memory shows in the footprint, not in RSS.
    /// `started` is the root's. nil when the root is gone. The CPU is nil while any member is on
    /// its first sample: a partial sum would be a wrong figure, "—" is honest.
    /// Pass `descendants` when already known, to walk the process table once per tick.
    public func sampleTree(pid: Int32, descendants: [Int32]? = nil) -> ProcessSnapshot? {
        guard let root = sample(pid: pid) else { return nil }
        var footprint = root.footprint
        var cpu = root.cpu
        for child in descendants ?? Self.descendants(of: pid) {
            guard let c = sample(pid: child) else { continue }  // ended since the walk
            footprint += c.footprint
            cpu = cpu.flatMap { total in c.cpu.map { total + $0 } }
        }
        return ProcessSnapshot(pid: pid, footprint: footprint, cpu: cpu, started: root.started)
    }

    /// All processes below `pid`, children first. Stops at 512 so a runaway tree cannot stall.
    public static func descendants(of pid: Int32) -> [Int32] {
        var result: [Int32] = []
        var queue = [pid]
        var seen: Set<Int32> = [pid]
        while let next = queue.first, result.count < 512 {
            queue.removeFirst()
            var buffer = [Int32](repeating: 0, count: 256)
            let n = buffer.withUnsafeMutableBytes {
                proc_listchildpids(next, $0.baseAddress, Int32($0.count))
            }
            guard n > 0 else { continue }
            // It returns a count of ids on current systems; never read past the buffer.
            for child in buffer.prefix(min(Int(n), buffer.count)) where child > 0 && !seen.contains(child) {
                seen.insert(child)
                result.append(child)
                queue.append(child)
            }
        }
        return result
    }

    /// Forget processes no longer asked about.
    public func keep(only pids: Set<Int32>) {
        previous = previous.filter { pids.contains($0.key) }
    }

    static func started(_ pid: Int32) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec)
                    + TimeInterval(info.pbi_start_tvusec) / 1_000_000)
    }
}
