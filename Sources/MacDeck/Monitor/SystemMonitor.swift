import Foundation
import Darwin

/// A union of the visible windows' needs. The overview also shows power,
/// while a second window may need the battery independently of the overview.
struct MonitorDemand: OptionSet, Sendable {
    let rawValue: UInt8
    static let overview = Self(rawValue: 1 << 0)
    static let details = Self(rawValue: 1 << 1)
    static let battery = Self(rawValue: 1 << 2)
    static let all: Self = [.overview, .details, .battery]

    func collect(overview: () -> MachineSample,
                 details: (inout MachineSample) -> Void,
                 battery: (inout MachineSample) -> Void) -> MachineSample {
        var sample = contains(.overview) ? overview() : MachineSample()
        if contains(.details) { details(&sample) }
        if !isDisjoint(with: [.overview, .battery]) { battery(&sample) }
        return sample
    }
}

/// All rates are deltas over the actual elapsed time. New devices and counters
/// that have reset (e.g. on wake) establish a fresh baseline.
struct MachineSample {
    var cpu: Double?
    var memory: Double?
    var capacity: Double?
    var incoming: Double?
    var outgoing: Double?
    var battery: Int?
    var charging = false
    var gpu: Double?
    var thermal: String?
    // All storage and memory capacities are GiB.
    var swapUsed: Double?
    var swapTotal: Double?
    var diskFree: Double?
    var diskTotal: Double?
    var lowPower: Bool?
    var onAC: Bool?
    var fullyCharged: Bool?
    var batteryMinutes: Int?
    var uptime: TimeInterval?
    var chargingKnown: Bool = false

    static func fixture(_ n: Int) -> Self {
        let t = Double(n)
        return .init(cpu: 23 + 10 * sin(t * 0.42) + 5 * cos(t * 0.8),
                     memory: 57 + 4 * cos(t * 0.21) + 1.7 * sin(t * 0.6), capacity: 32,
                     incoming: 2e6 + 1.1e6 * cos(t * 0.4) + 5e5 * sin(t * 0.88),
                     outgoing: 510000 + 370000 * sin(t * 0.35) + 1.1e5 * sin(t * 1.8),
                     battery: 86, gpu: 29 + 14 * sin(t * 0.28) + 5 * cos(t * 0.68),
                     thermal: "正常", swapUsed: 1.25, swapTotal: 3, diskFree: 174.8, diskTotal: 460.4,
                     lowPower: false, onAC: false, fullyCharged: false, batteryMinutes: 312, uptime: 183_600 + t,
                     chargingKnown: true)
    }
}

actor SystemMonitor {
    struct Traffic {
        var rx: UInt64
        var tx: UInt64
    }

    struct Counters {
        var ticks: [UInt32]?
        var bytes: [String: Traffic]
        var time: TimeInterval

        func deltas(since previous: Counters?) -> MachineSample {
            var sample = MachineSample()
            guard let previous else { return sample }
            let elapsed = time - previous.time
            guard elapsed > 0, elapsed < 5 else { return sample }
            if let ticks, let old = previous.ticks { sample.cpu = SystemMonitor.load(old, ticks) }
            (sample.incoming, sample.outgoing) = SystemMonitor.rates(previous.bytes, bytes, seconds: elapsed)
            return sample
        }
    }

    private var last: Counters?
    private var gpu = MetricCache<Double>(interval: 2)
    private var disk = MetricCache<GiBPair>(interval: 15)
    var refreshCounts: (gpu: Int, disk: Int) { (gpu.attempts, disk.attempts) }

    func measure(demand: MonitorDemand = .all) -> MachineSample {
        let time = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        if !demand.contains(.overview) { last = nil }
        return demand.collect(overview: { overview(time: time) }, details: { sample in
            sample.uptime = time > 0 ? time : nil
            sample.thermal = Self.thermalLabel(ProcessInfo.processInfo.thermalState)
            let swap = Self.swapUsage()
            sample.swapUsed = swap?.part
            sample.swapTotal = swap?.total
            sample.gpu = gpu.read(at: time, using: Self.gpuUsage)
            let volume = disk.read(at: time, using: Self.dataVolume)
            sample.diskFree = volume?.part
            sample.diskTotal = volume?.total
        }, battery: { sample in
            sample.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            sample.readBattery()
        })
    }

    private func overview(time: TimeInterval) -> MachineSample {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        // Darwin continuous time includes sleep. Long gaps invalidate CPU and link deltas.
        let current = Counters(ticks: Self.cpuCounters(host), bytes: Self.interfaces(), time: time)
        var sample = current.deltas(since: last)
        last = current

        let process = ProcessInfo.processInfo
        let total = Double(process.physicalMemory)
        if total > 0 { sample.capacity = total / GiBPair.bytes }
        if let used = Self.memory(host) { sample.memory = Self.memoryPercent(used: used, total: total) }
        return sample
    }

    static func memoryPercent(used: Double, total: Double) -> Double? {
        guard total.isFinite, total > 0, (0...total).contains(used) else { return nil }
        return used / total * 100
    }

    static func load(_ before: [UInt32], _ after: [UInt32]) -> Double? {
        guard before.count == 4, after.count == 4 else { return nil }
        // A genuine UInt32 rollover still has a small forward delta. A reset
        // would look like billions of ticks in a sample of less than five seconds.
        let deltas = zip(before, after).map { $1 &- $0 }
        guard deltas.allSatisfy({ $0 <= UInt32(Int32.max) }) else { return nil }
        let ticks = deltas.map(Double.init)
        let total = ticks.reduce(0, +)
        guard total > 0 else { return nil }
        return 100 * (1 - ticks[Int(CPU_STATE_IDLE)] / total)
    }

    static func rates(_ before: [String: Traffic], _ after: [String: Traffic],
                      seconds: TimeInterval) -> (Double?, Double?) {
        guard seconds.isFinite, seconds > 0 else { return (nil, nil) }
        var valid = false
        var rx = 0.0, tx = 0.0
        for (name, b) in after {
            guard let a = before[name], b.rx >= a.rx, b.tx >= a.tx else { continue }
            valid = true
            rx += Double(b.rx - a.rx)
            tx += Double(b.tx - a.tx)
        }
        let down = rx / seconds, up = tx / seconds
        return valid && down.isFinite && up.isFinite ? (down, up) : (nil, nil)
    }

    private static func cpuCounters(_ host: host_t) -> [UInt32]? {
        var value = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: value) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &value) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let c = value.cpu_ticks
        return [c.0, c.1, c.2, c.3]
    }

    private static func memory(_ host: host_t) -> Double? {
        var v = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: v) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &v) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        // Mach active + wired + physical compressor pages, excluding inactive cache.
        let pages = Double(v.active_count) + Double(v.wire_count) + Double(v.compressor_page_count)
        return pages * Double(vm_kernel_page_size)
    }

    // NET_RT_IFLIST2 provides 64-bit byte counters, unlike getifaddrs on Darwin.
    // Limit traffic to physical en* links to avoid counting VPN traffic twice.
    private static func interfaces() -> [String: Traffic] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return [:] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &buffer, &size, nil, 0) == 0 else { return [:] }
        return buffer.withUnsafeBytes { raw in
            var offset = 0
            var totals: [String: Traffic] = [:]
            while offset + 4 <= size {
                let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard length >= 4, offset + length <= size else { break }
                defer { offset += length }
                guard raw[offset + 3] == RTM_IFINFO2, length >= MemoryLayout<if_msghdr2>.size else { continue }
                let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard info.ifm_flags & IFF_UP != 0, if_indextoname(UInt32(info.ifm_index), &name) != nil else { continue }
                let device = String(cString: name)
                guard device.hasPrefix("en") else { continue }
                totals[device] = Traffic(rx: info.ifm_data.ifi_ibytes, tx: info.ifm_data.ifi_obytes)
            }
            return totals
        }
    }
}
