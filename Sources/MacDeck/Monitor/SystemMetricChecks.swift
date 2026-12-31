import Foundation
import IOKit.ps

extension MachineSample {
    /// Synthetic counters, IOPS dictionaries and clocks only. Never invokes measure().
    static func enhancedSelfTest() -> [String] {
        var errors: [String] = []
        func check(_ valid: Bool, _ message: String) {
            if !valid { errors.append(message) }
        }
        let first = SystemMonitor.Counters(ticks: [.max - 4, 0, 20, 0], bytes: ["en0": .init(rx: 10, tx: 5)], time: 10)
        let initial = first.deltas(since: nil)
        check(initial.cpu == nil && initial.incoming == nil && initial.outgoing == nil, "初次采样缺少基线")
        var next = SystemMonitor.Counters(ticks: [5, 0, 50, 0], bytes: ["en0": .init(rx: 60, tx: 5)], time: 10.5)
        let delta = next.deltas(since: first)
        check(delta.cpu == 25 && delta.incoming == 100 && delta.outgoing == 0, "CPU 回绕或网速时间换算")
        next.time = 15
        let gap = next.deltas(since: first)
        check(gap.cpu == nil && gap.incoming == nil && gap.outgoing == nil, "长间隔后应重建基线")
        check(SystemMonitor.load([50, 2, 30, 0], [0, 0, 0, 0]) == nil, "CPU 重置")
        let reset = SystemMonitor.rates(["en0": .init(rx: .max, tx: 3)], ["en0": .init(rx: 0, tx: 4),
            "en1": .init(rx: 1, tx: 1)], seconds: 1)
        check(reset.0 == nil && reset.1 == nil, "网卡重置和新增接口")
        check(SystemMonitor.rates(first.bytes, next.bytes, seconds: .leastNonzeroMagnitude).0 == nil, "网速溢出")
        check(SystemMonitor.memoryPercent(used: 1, total: 4) == 25 &&
              SystemMonitor.memoryPercent(used: 0, total: 0) == nil &&
              SystemMonitor.memoryPercent(used: 5, total: 4) == nil, "内存范围")
        let pair = GiBPair(bytes: 1 << 30, totalBytes: 3 << 30)
        check(pair?.part == 1 && pair?.total == 3 && GiBPair(bytes: 2, totalBytes: 1) == nil &&
              GiBPair(bytes: 0, totalBytes: 0) == nil &&
              GiBPair(bytes: 0, totalBytes: 0, allowZeroTotal: true)?.part == 0, "GiB、零交换空间或无效磁盘")
        check(Set([ProcessInfo.ThermalState.nominal, .fair, .serious, .critical]
            .compactMap(SystemMonitor.thermalLabel)).count == 4, "系统热状态映射")
        let key = "Device Utilization %"
        for bad: Any in [true, -1, 101, Double.nan, Double.infinity, "45"] {
            check(SystemMonitor.utilization([key: bad]) == nil, "GPU 非法读数")
        }
        check(SystemMonitor.utilization([key: 0]) == 0 && SystemMonitor.utilization([key: 100]) == 100 &&
              SystemMonitor.utilization(["GPU Utilization %": 2.5]) == 2.5 &&
              SystemMonitor.utilization(["Renderer Utilization %": 15]) == nil, "GPU 百分比来源")
        // These closures stand in for the expensive platform readers; a
        // skipped group must not even invoke the corresponding reader.
        for (request, expected) in [(MonitorDemand(), [0, 0, 0]), (.overview, [1, 0, 1]),
                                    (.details, [0, 1, 0]), (.battery, [0, 0, 1]),
                                    ([.details, .battery], [0, 1, 1]),
                                    ([.details, .overview], [1, 1, 1]), (.all, [1, 1, 1])] {
            var attempts = [0, 0, 0]
            let sample = request.collect(overview: {
                attempts[0] += 1
                return MachineSample(cpu: 0, outgoing: 0)
            }, details: { sample in
                attempts[1] += 1
                sample.gpu = 0
                sample.swapUsed = 0
            }, battery: { sample in
                attempts[2] += 1
                sample.battery = 0
            })
            check(attempts == expected && sample.cpu == (expected[0] == 1 ? 0 : nil) &&
                  sample.gpu == (expected[1] == 1 ? 0 : nil) &&
                  sample.battery == (expected[2] == 1 ? 0 : nil), "按需采样分组、共享电量或零值")
        }
        var cache = MetricCache<Int>(interval: 2)
        check(cache.read(at: 0) { 1 } == 1, "首次读取")
        check(cache.read(at: 1.99) { 2 } == 1 && cache.attempts == 1, "重复读取未节流")
        check(cache.read(at: 2) { nil } == nil && cache.read(at: 3) { 3 } == nil &&
              cache.attempts == 2, "失败未清除缓存或反复重试")
        check(cache.read(at: 4) { 4 } == 4 && cache.read(at: 1) { 5 } == 5, "缓存恢复与时钟回退")

        func parse(_ overrides: [String: Any]) -> MachineSample {
            var item: [String: Any] = [
                kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
                kIOPSCurrentCapacityKey: 30, kIOPSMaxCapacityKey: 60, kIOPSIsChargingKey: false,
                kIOPSTimeToEmptyKey: 120, kIOPSTimeToFullChargeKey: 42
            ]
            item.merge(overrides) { _, new in new }
            if item[kIOPSIsChargingKey] is NSNull { item.removeValue(forKey: kIOPSIsChargingKey) }
            var sample = MachineSample()
            sample.applyBattery(item)
            return sample
        }
        let battery = parse([:])
        check(battery.battery == 50 && battery.onAC == false && !battery.charging &&
              battery.fullyCharged == nil && battery.batteryMinutes == 120, "电池放电")
        let charging = parse([kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSIsChargingKey: true])
        check(charging.onAC == true && charging.chargingKnown && charging.charging && charging.batteryMinutes == 42, "电池充电")
        for unknown: Any in [NSNull(), 0, "false"] {
            let ac = parse([kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSIsChargingKey: unknown])
            check(ac.onAC == true && !ac.chargingKnown && !ac.charging && ac.batteryMinutes == nil, "接电但充电状态未知")
        }
        check(!MachineSample().chargingKnown && MachineSample.fixture(0).chargingKnown, "充电状态默认值与演示")
        for full in [true, false] {
            let ac = parse([kIOPSPowerSourceStateKey: kIOPSACPowerValue, kIOPSIsChargedKey: full])
            check(ac.chargingKnown && !ac.charging && ac.fullyCharged == full && ac.batteryMinutes == nil, "接电暂停或已充满")
        }
        for unknown in [-1, 0, 65535] {
            check(parse([kIOPSTimeToEmptyKey: unknown]).batteryMinutes == nil, "未知电池估时")
        }
        check(parse([kIOPSPowerSourceStateKey: kIOPSOffLineValue]).batteryMinutes == nil &&
              parse([kIOPSIsChargingKey: true]).batteryMinutes == nil, "供电来源与充电状态不一致")
        check(parse([kIOPSIsPresentKey: false]).battery == nil && parse([kIOPSTypeKey: "UPS"]).battery == nil &&
              parse([kIOPSMaxCapacityKey: 0]).battery == nil && parse([kIOPSCurrentCapacityKey: 61]).battery == nil &&
              parse([kIOPSCurrentCapacityKey: 0]).battery == 0, "内置电池缺失、越界或真实零")
        return errors
    }
}
