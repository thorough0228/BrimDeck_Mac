import Foundation
import Darwin

private actor DeferredReport {
    private var pending: [Int: CheckedContinuation<PowerReport, Error>] = [:]
    private(set) var count = 0

    func read() async throws -> PowerReport {
        count += 1
        // Intentionally ignore cancellation to simulate an uncooperative slow provider.
        return try await withCheckedThrowingContinuation { pending[count] = $0 }
    }

    func finish(_ index: Int, _ result: Result<PowerReport, Error>) {
        precondition(pending[index] != nil)
        pending.removeValue(forKey: index)?.resume(with: result)
    }
}

@main
struct PowerChecks {
    typealias Object = [String: Any]

    static func main() async throws {
        let args = CommandLine.arguments
        if args.count > 1 {
            try child(Array(args.dropFirst()))
            return
        }
        precondition(DevicePowerModel.selfTest().isEmpty)
        try checkReports()
        try await checkModel()
        try await checkProcesses()
        print("PASS · power self-test and offline regression suite")
    }

    static func parse(_ group: Object) throws -> PowerReport {
        let data = try JSONSerialization.data(withJSONObject: ["SPBluetoothDataType": [group]])
        return try PowerReport.parse(data)
    }

    static func rows(_ items: [Object]) throws -> [PowerDevice] {
        guard case .connected(let devices) = try parse(["device_connected": items])
        else { throw PowerReadError.invalidReport }
        return devices
    }

    static func checkReports() throws {
        let left: Object = ["device_batteryLevelLeft": " 0 % ", "device_batteryLevelRight": "99%",
                            "device_batteryLevelCase": "100％", "device_batteryLevelMain": "52%"]
        let main: Object = ["device_batteryLevelMain": 63, "device_batteryLevelCase": "0%"]
        let single: Object = ["device_battery_level_right": "17", "device_batteryLevelMain": "44%"]
        let headsets = try rows([["A": left], ["B": main], ["C": single]])
        precondition(headsets[0].levels.map(\.label) == ["左耳", "右耳", "充电盒"])
        precondition(headsets[0].levels.map(\.percent) == [0, 99, 100])
        precondition(headsets[1].levels.map(\.percent) == [63, 0])
        precondition(headsets[1].levels.map(\.label) == ["电量", "充电盒"])
        precondition(headsets[2].levels == [PowerLevel(label: "右耳", percent: 17)])
        let kinds = try rows([
            ["D": ["device_minorType": "keyboard", "device_batteryLevel": 0]],
            ["E": ["device_minorType": "Mouse", "device_batteryPercent": "41%"]],
            ["F": ["device_minorType": "Trackpad", "device_battery_percentage": "68 %"]],
            ["G": ["device_minorType": "Headphones", "device_batteryLevelCombined": 91]],
            ["H": ["device_rssi": -33, "device_productID": 60]]
        ])
        precondition(kinds.map(\.symbol) == ["keyboard", "computermouse", "trackpad", "headphones", "dot.radiowaves.left.and.right"])
        precondition(kinds.map { $0.levels.first?.percent } == [0, 41, 68, 91, nil])
        print("PASS · component readings, case with main level, one ear only, explicit zero, device types")

        let bad: [Any] = [true, false, "101%", "50%%", "0x55", "-1", "unknown", NSNull(), 255, 3.5, 0.9,
                          ["unexpected": "3%"], "", "43% charging", -2]
        for value in bad {
            let row = try rows([["A": ["device_batteryLevel": value]]])
            precondition(row.count == 1 && row[0].levels.isEmpty)
        }
        let conflicting = try rows([["Y": ["device_batteryLevel": 62, "device_batteryPercent": "88%"]]])
        precondition(conflicting.first?.levels.isEmpty == true)
        for text in ["", "{}", "null", "[]", #"{"SPBluetoothDataType":[]}"#,
                     #"{"SPBluetoothDataType":[{"other":{}}]}"#, #"{"SPBluetoothDataType":[{"device_connected":"bad"}]}"#] {
            do {
                _ = try PowerReport.parse(Data(text.utf8))
                preconditionFailure("Malformed report accepted")
            } catch PowerReadError.invalidReport {}
        }
        print("PASS · invalid report, malformed fields, booleans, non-integers, range checks and conflicts")

        let paired: [Object] = [["P": ["device_batteryLevel": "93%"]]]
        let unconnected = try parse(["device_not_connected": paired])
        precondition(unconnected == .connected([]))
        let controller = try parse(["controller_properties": ["controller_powerState": "attrib_on"]])
        precondition(controller == .connected([]))
        let disabled = try parse(["controller_properties": ["controller_powerState": "attrib_off"], "device_connected": paired])
        precondition(disabled == .bluetoothOff)
        let mixed: [Object] = [
            ["_name": "First", "device_connected": "attrib_Yes", "device_batteryLevel": "11%"],
            ["_name": "Second", "device_connected": "attrib_No", "device_batteryLevel": "22%"],
            ["Third": ["device_paired": "attrib_Yes", "device_batteryLevel": "33%"]]
        ]
        guard case .connected(let explicit) = try parse(["devices": mixed, "device_not_connected": paired])
        else { preconditionFailure("Missing explicit report") }
        precondition(explicit.count == 1 && explicit[0].levels.first?.percent == 11)
        let contradiction = try rows([["Other": ["connected": false, "device_batteryLevel": 24]],
                                      ["Other": ["connected": true, "device_connectionState": "disconnected"]]])
        precondition(contradiction.isEmpty)
        print("PASS · paired-only exclusion, controller-only, powered off, explicit connection checks")

        let id1 = "02:00:00:00:00:01", id2 = "02:00:00:00:00:02"
        let a: Object = ["Twin": ["device_address": id1, "device_batteryLevel": "35%"]]
        let b: Object = ["Twin": ["device_address": id2, "device_batteryLevel": "70%"]]
        let sameName = try rows([a, b, a])
        let reordered = try rows([b, ["Renamed": ["device_address": id1, "device_batteryLevel": "34%"]]])
        precondition(sameName.count == 2 && sameName[0].id != sameName[1].id)
        precondition(sameName.map(\.id) == reordered.reversed().map(\.id))
        let masked = try rows([[id1: ["device_batteryLevel": 22]], ["02-00-00-00-00-02": [:]],
                               ["sample-serial": ["device_serialNumber": "sample-serial"]]])
        precondition(masked.allSatisfy { $0.name == "蓝牙设备" })
        precondition((sameName + masked).allSatisfy { !$0.id.contains(id1) && !$0.id.contains(id2) &&
            !$0.id.contains("sample-serial") && !$0.id.contains("Twin") })
        let noID = try rows([["T": [:]], ["T": [:]]])
        precondition(noID.count == 2 && noID[0].id != noID[1].id)
        print("PASS · duplicate reports, anonymous devices, same-name identity, address and serial redaction")
    }

    @MainActor private static func until(_ ready: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await ready() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw PowerReadError.timeout
    }

    @MainActor static func checkModel() async throws {
        let provider = DeferredReport()
        var clock = 0.0
        let model = DevicePowerModel(read: { try await provider.read() }, uptime: { clock })
        let report = PowerReport.connected(try rows([["A": ["device_batteryLevel": "61%"]]]))
        model.refresh()
        model.setVisible(true)
        await Task.yield()
        let initial = await provider.count
        precondition(initial == 0 && !model.isLoading && model.updatedAt == nil)
        model.refresh()
        model.refresh()
        try await until { await provider.count == 1 }
        precondition(model.isLoading)
        await provider.finish(1, .success(report))
        try await until { !model.isLoading }
        precondition(model.devices.first?.levels.first?.percent == 61 && model.updatedAt != nil)
        clock = 4.99
        model.refresh()
        precondition(!model.isLoading && model.devices.count == 1)
        clock = 5
        model.refresh()
        precondition(model.isLoading && model.devices.isEmpty && model.updatedAt == nil)
        try await until { await provider.count == 2 }
        await provider.finish(2, .success(.connected([])))
        try await until { !model.isLoading }
        precondition(model.status.contains("未报告") && model.devices.isEmpty && model.updatedAt != nil)

        clock = 10
        model.refresh()
        try await until { await provider.count == 3 }
        model.setVisible(false)
        precondition(!model.isLoading && model.devices.isEmpty && model.updatedAt == nil)
        model.setVisible(true)
        clock = 15
        model.refresh()
        try await until { await provider.count == 4 }
        await provider.finish(3, .success(report))
        try await Task.sleep(for: .milliseconds(20))
        precondition(model.devices.isEmpty && model.updatedAt == nil && model.isLoading)
        await provider.finish(4, .failure(PowerReadError.timeout))
        try await until { !model.isLoading }
        precondition(model.status.contains("超时") && model.updatedAt == nil)
        clock = 20
        model.refresh()
        try await until { await provider.count == 5 }
        model.setDemo(true)
        let samples = model.devices
        precondition(model.isDemo && samples.count == 4 && !model.isLoading)
        await provider.finish(5, .success(report))
        model.refresh()
        model.setVisible(false)
        try await Task.sleep(for: .milliseconds(20))
        let demoCount = await provider.count
        precondition(model.devices == samples && demoCount == 5)
        model.setDemo(false)
        precondition(model.devices.isEmpty && model.updatedAt == nil)
        model.setVisible(true)
        clock = 25
        model.refresh()
        try await until { await provider.count == 6 }
        model.stop()
        await provider.finish(6, .success(report))
        try await Task.sleep(for: .milliseconds(20))
        precondition(!model.isDemo && !model.isLoading && model.devices.isEmpty && model.updatedAt == nil)
        print("PASS · manual reads, reentry, throttle, disconnect, timeout, hide/reopen, late replies, demo and stop")
    }

    // Only the test binary is launched. Child outputs are fixed bytes, never a device report.
    static func child(_ args: [String]) throws {
        switch args.first {
        case "--small":
            FileHandle.standardOutput.write(Data(repeating: 65, count: 4096))
        case "--large":
            FileHandle.standardOutput.write(Data(repeating: 66, count: PowerProfiler.byteLimit + 1))
        case "--idle", "--closed":
            try String(getpid()).write(toFile: args[1], atomically: true, encoding: .utf8)
            if args.first == "--closed" { try FileHandle.standardOutput.close() }
            sleep(8)
        default: exit(2)
        }
    }

    static func checkProcesses() async throws {
        let profiler = PowerProfiler()
        let binary = Bundle.main.executableURL!
        let marker = binary.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker) }
        let small = try await profiler.run(executable: binary, arguments: ["--small"], timeout: .seconds(2))
        precondition(small.count == 4096)
        do {
            _ = try await profiler.run(executable: binary, arguments: ["--bad"], timeout: .seconds(2))
            preconditionFailure("Bad child accepted")
        } catch PowerReadError.unavailable {}
        do {
            _ = try await profiler.run(executable: binary, arguments: ["--large"], timeout: .seconds(2))
            preconditionFailure("Oversized output accepted")
        } catch PowerReadError.oversized {}
        let start = ContinuousClock.now
        do {
            _ = try await profiler.run(executable: binary, arguments: ["--closed", marker.path], timeout: .milliseconds(500))
            preconditionFailure("Early EOF bypassed timeout")
        } catch PowerReadError.timeout {}
        precondition(ContinuousClock.now - start < .seconds(2))
        try assertReaped(marker)
        try FileManager.default.removeItem(at: marker)
        let slow = Task { try await profiler.run(executable: binary, arguments: ["--idle", marker.path], timeout: .seconds(6)) }
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: marker.path) {
            try await Task.sleep(for: .milliseconds(5))
        }
        let cancelAt = ContinuousClock.now
        slow.cancel()
        do {
            _ = try await slow.value
            preconditionFailure("Cancellation ignored")
        } catch is CancellationError {}
        precondition(ContinuousClock.now - cancelAt < .seconds(1))
        try assertReaped(marker)
        print("PASS · isolated helper, nonzero exit, bounded pipe, early EOF timeout, cancellation and child reaping")
    }

    private static func assertReaped(_ marker: URL) throws {
        let text = try String(contentsOf: marker, encoding: .utf8)
        guard let pid = pid_t(text), pid > 0 else { throw PowerReadError.unavailable }
        precondition(kill(pid, 0) == -1 && errno == ESRCH)
    }
}
