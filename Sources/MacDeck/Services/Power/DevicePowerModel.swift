import Combine
import Foundation

struct PowerLevel: Equatable, Sendable {
    let label: String
    let percent: Int
}

struct PowerDevice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let symbol: String
    let levels: [PowerLevel]
}

@MainActor
final class DevicePowerModel: ObservableObject {
    @Published private(set) var status = "点「读取设备」查看已连接的蓝牙设备"
    @Published private(set) var isLoading = false
    @Published private(set) var devices: [PowerDevice] = []
    @Published private(set) var updatedAt: Date?
    @Published private(set) var isDemo = false

    private var visible = false
    private var request: Task<Void, Never>?
    private var nextAttempt = -Double.infinity
    private let read: @Sendable () async throws -> PowerReport
    private let uptime: () -> TimeInterval

    convenience init() {
        let profiler = PowerProfiler()
        self.init(read: { try await profiler.read() })
    }

    init(read: @escaping @Sendable () async throws -> PowerReport,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.read = read
        self.uptime = uptime
    }

    deinit { request?.cancel() }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        if !visible && !isDemo { clear() }
    }

    func setDemo(_ demo: Bool) {
        guard isDemo != demo else { return }
        clear()
        isDemo = demo
        if demo { showDemo() }
    }

    private func showDemo() {
        devices = [
            PowerDevice(id: "demo-earbuds", name: "AirPods Pro", symbol: "airpodspro", levels: [
                PowerLevel(label: "左耳", percent: 86), PowerLevel(label: "右耳", percent: 79),
                PowerLevel(label: "充电盒", percent: 42)
            ]),
            PowerDevice(id: "demo-keyboard", name: "妙控键盘", symbol: "keyboard",
                        levels: [PowerLevel(label: "电量", percent: 94)]),
            PowerDevice(id: "demo-mouse", name: "妙控鼠标", symbol: "computermouse",
                        levels: [PowerLevel(label: "电量", percent: 16)]),
            PowerDevice(id: "demo-speaker", name: "蓝牙音箱", symbol: "hifispeaker", levels: [])
        ]
        updatedAt = Date()
        status = "演示数据"
    }

    private func clear() {
        request?.cancel()
        request = nil
        devices = []
        updatedAt = nil
        isLoading = false
        status = "点「读取设备」查看已连接的蓝牙设备"
    }

    func refresh() {
        if isDemo { showDemo(); return }
        guard visible, !isLoading else { return }
        let now = uptime()
        guard now >= nextAttempt else {
            status = "两次读取请间隔至少 5 秒"
            return
        }
        nextAttempt = now + 5
        devices = []
        updatedAt = nil
        isLoading = true
        status = "正在读取已连接设备…"
        request = Task { [weak self, read] in
            let result: Result<PowerReport, Error>
            do {
                try Task.checkCancellation()
                result = .success(try await read())
            } catch { result = .failure(error) }
            // A cancelled provider may still return after another panel has reopened.
            guard !Task.isCancelled, let self, self.visible, !self.isDemo else { return }
            self.request = nil
            self.isLoading = false
            switch result {
            case .success(let report):
                self.updatedAt = Date()
                switch report {
                case .bluetoothOff:
                    self.status = "蓝牙已关闭"
                case .connected(let devices):
                    self.devices = devices
                    if devices.isEmpty { self.status = "系统未报告已连接设备" }
                    else if devices.allSatisfy({ $0.levels.isEmpty }) { self.status = "系统未提供设备电量" }
                    else { self.status = "已连接 \(devices.count) 台设备" }
                }
            case .failure(let error):
                switch error as? PowerReadError {
                case .timeout: self.status = "读取超时，请稍后刷新"
                case .oversized: self.status = "设备报告过大，未读取"
                case .invalidReport: self.status = "系统未提供可识别的蓝牙报告"
                default: self.status = "无法读取设备，请检查蓝牙后重试"
                }
            }
        }
    }

    func stop() {
        visible = false
        isDemo = false
        clear()
    }

    static func selfTest() -> [String] {
        let model = DevicePowerModel()
        let sample = #"{"SPBluetoothDataType":[{"device_connected":[{"A":{"device_batteryLevelLeft":"0%","device_batteryLevelRight":"81%"}}],"device_not_connected":[{"B":{"device_batteryLevel":"40%"}}]}]}"#
        guard case .connected(let rows) = try? PowerReport.parse(Data(sample.utf8)),
              rows.count == 1, rows[0].levels.map(\.percent) == [0, 81] else { return ["蓝牙电量解析异常"] }
        model.setVisible(true)
        guard !model.isLoading && model.devices.isEmpty else { return ["设备页不应自动读取"] }
        model.setDemo(true)
        guard model.devices.first?.levels.count == 3 else { return ["设备电量演示异常"] }
        model.stop()
        return model.devices.isEmpty && model.updatedAt == nil ? [] : ["设备电量未清空"]
    }
}
