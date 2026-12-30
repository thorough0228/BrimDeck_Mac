import SwiftUI

struct SystemHint: View {
    let section: SystemSection
    let demo: Bool
    let enabled: Bool

    var body: some View {
        if !demo && !enabled {
            Label("监控已关闭 · 不采样或读取设备", systemImage: "pause.circle")
        } else {
            let hint = switch section {
            case .overview: "内存估算 · 活跃 + 有线 + 压缩　网速 · en* 接口"
            case .details: "容量单位为 GiB，缺失值显示为「—」"
            case .devices: demo ? "演示期间不读取本机蓝牙设备" : "仅在本机按需读取已连接的蓝牙设备，所有屏幕离开设备页后清除"
            }
            Label(demo ? "模拟数据 · " + hint : hint, systemImage: demo ? "play.rectangle" : "lock")
                .minimumScaleFactor(0.85)
        }
    }
}

@MainActor
final class SystemHistory: ObservableObject {
    @Published var samples: [MachineSample] = []
}

struct SystemSampleCount: View {
    @ObservedObject var history: SystemHistory
    var body: some View {
        Text(history.samples.isEmpty ? "暂无采样" : "最近 \(history.samples.count) 次采样")
    }
}

struct SystemPage: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var state: DeckState

    @ObservedObject private var readings: SystemHistory

    init(model: DashboardModel, state: DeckState) {
        self.model = model
        self.state = state
        self.readings = model.systemHistory
    }

    private var sample: MachineSample { readings.samples.last ?? MachineSample() }

    var body: some View {
        if !model.isDemo && !model.sources.monitor {
            VStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg").font(.system(size: 27)).foregroundStyle(Ink.mint)
                Text("系统监控已关闭").font(.system(size: 16, weight: .semibold))
                Text("开启后仅在查看系统页时采样。蓝牙设备需单独点击读取。").foregroundStyle(Ink.muted)
                Button { model.sources.monitor = true } label: {
                    Label("开启系统监控", systemImage: "waveform.path.ecg")
                        .padding(.horizontal, 14).frame(height: 34)
                }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).card(tint: Ink.mint)
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 4) {
                    tab(.overview, "概览", "chart.xyaxis.line")
                    tab(.details, "详情", "list.bullet.rectangle")
                    tab(.devices, "设备", "headphones")
                    Spacer(minLength: 4)
                    if state.systemSection == .devices {
                        DeviceReadButton(power: model.power)
                    } else if state.systemSection == .details {
                        Label("仅在系统页展开时采样", systemImage: "waveform.path")
                            .foregroundStyle(Ink.muted)
                    } else if let battery = SystemReading.battery(sample) {
                        Label("\(SystemReading.supply(sample)) \(battery)%", systemImage: sample.charging
                              ? "battery.100percent.bolt" : "battery.\(battery / 25 * 25)percent")
                            .monospacedDigit().foregroundStyle(battery <= 20 ? Ink.amber : Ink.muted)
                    }
                }
                .font(.system(size: 11.5)).padding(.trailing, 4).frame(height: 32)
                switch state.systemSection {
                case .overview:
                    HStack(spacing: 12) {
                        plot("CPU", "cpu", Ink.blue, \.cpu, percent: true)
                        plot("内存", "memorychip", Ink.purple, \.memory, percent: true)
                    }
                    HStack(spacing: 12) {
                        plot("下载", "arrow.down", Ink.mint, \.incoming)
                        plot("上传", "arrow.up", Ink.apricot, \.outgoing)
                    }
                case .details:
                    SystemDetails(history: readings.samples)
                case .devices:
                    DevicePage(sample: readings.samples.last, power: model.power)
                        .id(model.isDemo)
                }
            }
        }
    }

    private func tab(_ section: SystemSection, _ title: String, _ icon: String) -> some View {
        let selected = state.systemSection == section
        return Button { state.systemSection = section } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .frame(width: 77, height: 32)
        }
        .buttonStyle(DeckButtonStyle(tint: selected ? Ink.mint : .white, active: selected))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func plot(_ label: String, _ symbol: String, _ tint: Color,
                      _ field: KeyPath<MachineSample, Double?>, percent: Bool = false) -> some View {
        let values = readings.samples.map { sample in
            sample[keyPath: field].flatMap { $0.isFinite && $0 >= 0 && (!percent || $0 <= 100) ? $0 : nil }
        }
        let current = values.last ?? nil
        let peak = values.compactMap { $0 }.max()
        let reading = current.map { format($0, percent: percent) }
        let fallback = values.count < 2 ? "采样中" : "暂无数据"
        let summary = peak.map { "峰值 " + format($0, percent: percent) } ?? ""
        return VStack(spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(label).font(.system(size: 13, weight: .semibold))
                if field == \.memory, let size = sample.capacity, size.isFinite, size > 0 {
                    Text(String(format: "%.0f GiB", size)).foregroundStyle(Ink.muted).font(.system(size: 11))
                }
                Spacer(minLength: 4)
                Text(reading ?? fallback)
                    .font(.system(size: reading == nil ? 13 : 19, weight: .semibold, design: .rounded))
                    .foregroundStyle(reading == nil ? Ink.muted : .white)
                    .monospacedDigit().minimumScaleFactor(0.75)
            }
            .lineLimit(1)
            .frame(height: 23)
            HStack {
                Text(summary)
                Spacer()
            }
            .font(.system(size: 10.5)).monospacedDigit().foregroundStyle(Ink.muted)
            .frame(height: 12)
            Trend(values: values, tint: tint, ceiling: percent ? 100 : nil)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
        .frame(width: 278, height: 113)
        .card(tint: tint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)，\(reading ?? fallback)，\(summary)")
    }

    private func format(_ rate: Double, percent: Bool) -> String {
        if percent { return String(format: "%.1f%%", rate) }
        if rate >= 1e9 { return String(format: "%.2f GB/s", rate / 1e9) }
        if rate >= 1e6 { return String(format: "%.2f MB/s", rate / 1e6) }
        if rate >= 1e3 { return String(format: "%.1f KB/s", rate / 1e3) }
        return String(format: "%.0f B/s", rate)
    }
}

struct Trend: View {
    let values: [Double?]
    let tint: Color
    let ceiling: Double?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Canvas { context, size in
            var guides = Path()
            for n in 1...3 {
                let y = size.height * Double(n) / 4
                guides.move(to: CGPoint(x: 0, y: y))
                guides.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(guides, with: .color(.white.opacity(contrast == .increased ? 0.25 : 0.09)),
                           style: .init(lineWidth: 1, dash: [2, 4]))
            let maximum = max(1, ceiling ?? (values.compactMap { $0 }.max() ?? 0))
            let step = (size.width - 6) / 59
            // Keep the original sampling slots. Missing samples break the path.
            let segments = values.indices.split { values[$0] == nil }
            for segment in segments {
                let points = segment.map { index in
                    CGPoint(x: size.width - 3 - Double(values.count - 1 - index) * step,
                            y: (size.height - 8) * (1 - (values[index] ?? 0) / maximum) + 4)
                }
                guard let first = points.first, let last = points.last else { continue }
                var line = Path()
                line.addLines(points)
                var area = line
                area.addLine(to: CGPoint(x: last.x, y: size.height))
                area.addLine(to: CGPoint(x: first.x, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(Gradient(colors: [tint.opacity(0.36), tint.opacity(0.02)]),
                                                          startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(line, with: .color(tint), style: .init(lineWidth: contrast == .increased ? 2.5 : 1.7,
                                                                      lineCap: .round, lineJoin: .round))
                if points.count == 1 || segment.last == values.indices.last {
                    context.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(tint))
                }
            }
        }
    }
}

enum SystemReading {
    static func percent(_ n: Double?) -> Double? {
        n.flatMap { (0...100).contains($0) ? $0 : nil }
    }

    static func battery(_ sample: MachineSample) -> Int? {
        sample.battery.flatMap { (0...100).contains($0) ? $0 : nil }
    }

    static func supply(_ sample: MachineSample) -> String {
        if sample.charging { return "充电中" }
        if sample.onAC == true {
            if sample.fullyCharged == true { return "已接电 · 已充满" }
            return sample.chargingKnown ? "已接电 · 未充电" : "已接电"
        }
        if sample.onAC == false { return "电池供电" }
        return sample.fullyCharged == true ? "已充满" : "供电状态未知"
    }

    static func estimate(_ sample: MachineSample) -> String {
        guard let minutes = sample.batteryMinutes, minutes > 0,
              sample.fullyCharged != true, sample.charging || sample.onAC == false else {
            return "暂无时间估算"
        }
        let time = duration(minutes: minutes)
        return sample.charging ? "约 \(time)后充满" : "预计可用 \(time)"
    }

    static func duration(minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        if minutes.isMultiple(of: 60) { return "\(minutes / 60) 小时" }
        return "\(minutes / 60) 小时 \(minutes % 60) 分"
    }

    static func uptime(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "—" }
        let minutes = Int(seconds) / 60
        if minutes == 0 { return "不足 1 分钟" }
        if minutes >= 1440 { return "\(minutes / 1440) 天 \(minutes / 60 % 24) 小时" }
        return duration(minutes: minutes)
    }

    static func capacity(_ n: Double?) -> String {
        guard let n, n.isFinite, n >= 0 else { return "—" }
        if n == 0 { return "0 GiB" }
        if n < 0.01 { return "< 0.01 GiB" }
        return String(format: n < 10 ? "%.2f GiB" : "%.1f GiB", n)
    }
}

struct SystemDetails: View {
    let history: [MachineSample]
    private var sample: MachineSample { history.last ?? MachineSample() }

    var body: some View {
        let values = history.map { SystemReading.percent($0.gpu) }
        let gpu = SystemReading.percent(sample.gpu)
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                metric("GPU", "square.stack.3d.up", Ink.blue,
                       gpu.map { String(format: "%.1f%%", $0) } ?? "—") {
                    if values.contains(where: { $0 != nil }) {
                        Trend(values: values, tint: Ink.blue, ceiling: 100)
                    } else {
                        Text("暂无可靠读数")
                    }
                }
                metric("系统热状态", "thermometer.medium", Ink.apricot, sample.thermal ?? "—") {
                    Text("macOS 热状态等级")
                }
                metric("运行时长", "clock", Ink.mint, SystemReading.uptime(sample.uptime)) {
                    Text("自本次启动以来")
                }
            }
            HStack(spacing: 12) {
                storage("交换空间", "memorychip", Ink.purple, "已用", sample.swapUsed, sample.swapTotal)
                storage("系统数据卷", "internaldrive", Ink.blue, "可用", sample.diskFree, sample.diskTotal)
            }
        }
        .frame(width: 568, height: 236)
    }

    private func metric<Detail: View>(_ title: String, _ icon: String, _ tint: Color, _ value: String,
                                      @ViewBuilder detail: () -> Detail) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
            Text(value).font(.system(size: 20, weight: .semibold, design: .rounded))
                .foregroundStyle(value == "—" ? Ink.muted : .white)
                .minimumScaleFactor(0.7).monospacedDigit()
            detail().font(.system(size: 11.5)).foregroundStyle(Ink.muted).frame(height: 27)
        }
        .lineLimit(1).padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 113, maxHeight: 113, alignment: .leading)
        .card(tint: tint).accessibilityElement(children: .combine)
    }

    private func storage(_ title: String, _ icon: String, _ tint: Color, _ kind: String,
                         _ current: Double?, _ total: Double?) -> some View {
        let ratio: Double? = {
            guard let current, let total, total.isFinite, total > 0, (0...total).contains(current) else { return nil }
            return current / total
        }()
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
                Spacer()
                Text(ratio.map { String(format: "\(kind) %.1f%%", $0 * 100) } ?? kind)
                    .foregroundStyle(Ink.muted)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(SystemReading.capacity(current)).font(.system(size: 20, weight: .semibold, design: .rounded))
                Spacer(minLength: 4)
                Text("共 " + SystemReading.capacity(total)).foregroundStyle(Ink.muted)
            }
            GeometryReader { proxy in
                if let ratio {
                    Capsule().fill(Ink.rule).overlay(alignment: .leading) {
                        Capsule().fill(tint).frame(width: ratio * proxy.size.width)
                    }
                } else {
                    Capsule().strokeBorder(Ink.muted.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                }
            }.frame(height: 7)
        }
        .lineLimit(1).minimumScaleFactor(0.75).monospacedDigit()
        .padding(.horizontal, 15).frame(width: 278, height: 113)
        .card(tint: tint).accessibilityElement(children: .combine)
    }
}
