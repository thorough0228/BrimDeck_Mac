import Foundation

/// Explicit --system-sample-test only. No application, dashboard or peripheral service.
enum SystemSampleCheck {
    static func run() async -> Bool {
        let monitor = SystemMonitor()
        var samples: [MachineSample] = []
        for i in 0..<6 {
            if i > 0 {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return false }
            }
            samples.append(await monitor.measure())
        }
        let counts = await monitor.refreshCounts
        return report(samples, gpuAttempts: counts.gpu, diskAttempts: counts.disk)
    }

    // Report classifications only. Do not print measurements, interfaces or driver dictionaries.
    private static func report(_ samples: [MachineSample], gpuAttempts: Int, diskAttempts: Int) -> Bool {
        guard let first = samples.first else { return false }
        var passed = true
        func check<T>(_ name: String, _ key: KeyPath<MachineSample, T?>, valid: (T) -> Bool = { _ in true }) {
            let values = samples.compactMap { $0[keyPath: key] }
            let inRange = values.allSatisfy(valid)
            passed = passed && inRange
            print(name, inRange ? (values.isEmpty ? "不可用" : "有效") : "越界")
        }
        func verify(_ name: String, _ ok: Bool) {
            passed = passed && ok
            print(name, ok ? "通过" : "失败")
        }
        func percent(_ value: Double) -> Bool { (0...100).contains(value) }
        func nonnegative(_ value: Double) -> Bool { value.isFinite && value >= 0 }
        func paired(_ part: Double?, _ total: Double?) -> Bool {
            guard let part, let total else { return part == nil && total == nil }
            return part <= total
        }
        check("CPU 0…100%", \.cpu, valid: percent)
        check("GPU 0…100%", \.gpu, valid: percent)
        check("内存 0…100%", \.memory, valid: percent)
        check("物理内存 GiB", \.capacity) { $0.isFinite && $0 > 0 }
        check("接收 B/s", \.incoming, valid: nonnegative)
        check("发送 B/s", \.outgoing, valid: nonnegative)
        check("交换空间已用 GiB", \.swapUsed, valid: nonnegative)
        check("交换空间总量 GiB", \.swapTotal, valid: nonnegative)
        check("数据卷可用 GiB", \.diskFree, valid: nonnegative)
        check("数据卷总量 GiB", \.diskTotal) { $0.isFinite && $0 > 0 }
        check("热状态", \.thermal) { !$0.isEmpty }
        check("低电量模式", \.lowPower)
        check("电池 0…100%", \.battery) { (0...100).contains($0) }
        check("外部供电", \.onAC)
        print("正在充电", samples.contains(where: \.chargingKnown) ? "有效" : "不可用")
        check("已满", \.fullyCharged)
        check("电池估时 min", \.batteryMinutes) { (1..<65535).contains($0) }
        check("运行时长 s", \.uptime) { $0.isFinite && $0 > 0 }
        verify("电池估时条件", samples.allSatisfy {
            $0.batteryMinutes == nil || ($0.chargingKnown && $0.onAC == $0.charging && $0.fullyCharged != true)
        })
        verify("容量范围", samples.allSatisfy { paired($0.swapUsed, $0.swapTotal) && paired($0.diskFree, $0.diskTotal) })
        verify("首次采样基线", first.cpu == nil && first.incoming == nil && first.outgoing == nil)
        let times = samples.compactMap(\.uptime)
        func throttled(_ attempts: Int, interval: TimeInterval) -> Bool {
            guard times.count == samples.count, var last = times.first else { return false }
            var expected = 1
            for time in times.dropFirst() where time - last >= interval {
                expected += 1
                last = time
            }
            return expected == attempts && attempts < samples.count
        }
        verify("GPU 2s 节流", throttled(gpuAttempts, interval: 2))
        verify("数据卷 15s 节流", throttled(diskAttempts, interval: 15))
        print(passed ? "PASS: aggregate system checks" : "FAIL: aggregate system checks")
        return passed
    }
}
