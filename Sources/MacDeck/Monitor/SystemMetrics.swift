import Darwin
import Foundation
import IOKit
import IOKit.ps

/// Actor-owned. Failures replace previous values and share the same retry interval.
struct MetricCache<Value> {
    let interval: TimeInterval
    private var last: TimeInterval?
    private var value: Value?
    private(set) var attempts = 0

    init(interval: TimeInterval) { self.interval = interval }

    mutating func read(at now: TimeInterval, using fetch: () -> Value?) -> Value? {
        if let last, now >= last, now - last < interval { return value }
        last = now
        attempts += 1
        value = fetch()
        return value
    }
}

struct GiBPair {
    static let bytes = 1_073_741_824.0
    let part: Double
    let total: Double

    init?(bytes: UInt64, totalBytes: UInt64, allowZeroTotal: Bool = false) {
        guard bytes <= totalBytes, totalBytes > 0 || allowZeroTotal else { return nil }
        part = Double(bytes) / Self.bytes
        total = Double(totalBytes) / Self.bytes
    }
}

extension SystemMonitor {
    static func thermalLabel(_ state: ProcessInfo.ThermalState) -> String? {
        switch state {
        case .nominal: return "正常"
        case .fair: return "轻度"
        case .serious: return "严重"
        case .critical: return "危急"
        @unknown default: return nil
        }
    }

    // vm.swapusage publishes byte counts. An unallocated swap pool is a valid 0/0.
    static func swapUsage() -> GiBPair? {
        var usage = xsw_usage()
        var size = MemoryLayout.size(ofValue: usage)
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0,
              size == MemoryLayout.size(ofValue: usage) else { return nil }
        return GiBPair(bytes: usage.xsu_used, totalBytes: usage.xsu_total, allowZeroTotal: true)
    }

    // Available bytes on the writable Data volume. No enumeration or purgeable estimate.
    static func dataVolume() -> GiBPair? {
        let url = URL(fileURLWithPath: "/System/Volumes/Data", isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
              let free = values.volumeAvailableCapacity, free >= 0,
              let total = values.volumeTotalCapacity, total > 0 else { return nil }
        return GiBPair(bytes: UInt64(free), totalBytes: UInt64(total))
    }

    static func utilization(_ stats: [String: Any]) -> Double? {
        for key in ["Device Utilization %", "GPU Utilization %"] {
            guard let value = stats[key] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  (0...100).contains(value.doubleValue) else { continue }
            return value.doubleValue
        }
        return nil
    }

    // Driver-specific optional IORegistry counters. Report the busiest GPU with a
    // direct percentage, never infer load from clocks, memory or per-engine counts.
    static func gpuUsage() -> Double? {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var peak: Double?
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString,
                kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                  let value = utilization(stats) else { continue }
            peak = max(peak ?? value, value)
        }
        return IOIteratorIsValid(iterator) != 0 ? peak : nil
    }
}

extension MachineSample {
    mutating func readBattery() {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for source in sources {
            guard let item = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            else { continue }
            if applyBattery(item) { return }
        }
    }

    // IOPS reports supply, charging and full independently. An AC-connected
    // battery may be paused below 100%, with neither estimate applicable.
    @discardableResult
    mutating func applyBattery(_ item: [String: Any]) -> Bool {
        guard item[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              item[kIOPSIsPresentKey] as? Bool != false else { return false }
        func integer(_ key: String) -> Int? {
            guard let value = item[key] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
            return value as? Int
        }
        if let maximum = integer(kIOPSMaxCapacityKey), maximum > 0,
           let current = integer(kIOPSCurrentCapacityKey), (0...maximum).contains(current) {
            battery = Int(Double(current) * 100 / Double(maximum))
        }
        switch item[kIOPSPowerSourceStateKey] as? String {
        case kIOPSACPowerValue: onAC = true
        case kIOPSBatteryPowerValue: onAC = false
        default: onAC = nil
        }
        func flag(_ key: String) -> Bool? {
            guard let value = item[key] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
            return value.boolValue
        }
        let active = flag(kIOPSIsChargingKey)
        fullyCharged = flag(kIOPSIsChargedKey)
        chargingKnown = active != nil && !(active == true && (onAC == false || fullyCharged == true))
        charging = chargingKnown && active == true
        if let onAC, let active, onAC == active, fullyCharged != true,
           let minutes = integer(active ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey),
           minutes > 0, minutes < 65535 {
            batteryMinutes = minutes
        }
        return true
    }
}
