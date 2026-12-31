import SwiftUI

struct DeviceOverview: View {
    @ObservedObject var power: DevicePowerModel
    @ObservedObject var history: SystemHistory

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                PageTitle(page: .devices)
                Spacer()
                DeviceReadButton(power: power)
            }.frame(height: 32)
            DevicePage(sample: power.isDemo ? history.samples.last : history.battery, power: power)
        }
    }
}

struct DeviceReadButton: View {
    @ObservedObject var power: DevicePowerModel

    var body: some View {
        HStack(spacing: 9) {
            if let date = power.updatedAt {
                Text("更新于 " + DeckClock.time(date, seconds: true))
                    .monospacedDigit().foregroundStyle(Ink.muted)
            }
            Button { power.refresh() } label: {
                Label(power.isLoading ? "读取中…" : power.updatedAt == nil ? "读取设备" : "刷新",
                      systemImage: power.isLoading ? "hourglass" : "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 10).frame(height: 30)
            }
            .buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
            .disabled(power.isLoading)
            .help(power.isDemo ? "刷新演示样本" : "仅读取本机已连接的蓝牙设备，不会自动刷新")
        }
    }
}

struct DevicePage: View {
    let sample: MachineSample?
    @ObservedObject var power: DevicePowerModel

    var body: some View {
        HStack(spacing: 12) {
            BatteryCard(reading: sample)
            PeripheralCard(devices: power.devices, status: power.status, loading: power.isLoading)
        }
    }
}

struct BatteryCard: View {
    let reading: MachineSample?
    private var sample: MachineSample { reading ?? MachineSample() }
    private var percent: Int? { SystemReading.battery(sample) }
    private var low: Bool { percent.map { $0 <= 20 } ?? false }
    private var tint: Color { low ? Ink.amber : Ink.mint }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("内置电池", systemImage: "laptopcomputer")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if low {
                    Label("低电量", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(tint)
                }
            }
            Spacer()
            if let percent {
                HStack(alignment: .center, spacing: 6) {
                    Text("\(percent)%").monospacedDigit()
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                    if sample.charging {
                        Image(systemName: "bolt.fill").font(.system(size: 20)).foregroundStyle(tint)
                    }
                }
                GeometryReader { size in
                    let width = (size.size.width - 19 * 2) / 20
                    HStack(spacing: 2) {
                        ForEach(0..<20, id: \.self) { i in
                            let part = max(0, min(1, Double(percent) / 5 - Double(i)))
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Ink.rule)
                                .overlay(alignment: .leading) {
                                    Rectangle().fill(tint).frame(width: width * part)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 2))
                        }
                    }
                }.frame(height: 15).padding(.top, 6).accessibilityHidden(true)
                Spacer()
                Text(SystemReading.supply(sample)).font(.system(size: 13.5, weight: .semibold))
                if sample.charging || (sample.onAC == false && sample.fullyCharged != true) {
                    Text(SystemReading.estimate(sample)).foregroundStyle(Ink.muted)
                        .font(.system(size: 11.5)).padding(.top, 4)
                }
            } else if reading == nil {
                Label("等待首次采样", systemImage: "hourglass")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(Ink.muted)
            } else {
                Image(systemName: "questionmark.circle").font(.system(size: 24)).foregroundStyle(Ink.muted)
                    .accessibilityHidden(true)
                Text("暂无电池读数").font(.system(size: 15, weight: .semibold)).padding(.top, 10)
                Text(sample.onAC != nil || sample.chargingKnown || sample.fullyCharged != nil
                     ? SystemReading.supply(sample) : "本机可能没有内置电池")
                    .foregroundStyle(Ink.muted).padding(.top, 5)
            }
            Spacer()
            Rectangle().fill(Ink.rule).frame(height: 1)
            HStack {
                Text("低电量模式").foregroundStyle(Ink.muted)
                Spacer()
                Text(sample.lowPower.map { $0 ? "已开启" : "已关闭" } ?? "未知")
                    .foregroundStyle(sample.lowPower == true ? Ink.amber : .white)
            }.padding(.top, 12)
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .padding(16).frame(width: 198, height: 236)
        .card(tint: tint)
        .accessibilityElement(children: .combine)
    }
}

struct PeripheralCard: View {
    let devices: [PowerDevice]
    let status: String
    let loading: Bool
    @State private var requestedPage = 0
    private var last: Int { max(devices.count - 1, 0) / 4 }
    private var page: Int { min(last, requestedPage) }

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Text("蓝牙设备").font(.system(size: 13, weight: .semibold))
                if !devices.isEmpty {
                    Text("\(devices.count)").foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 3)
                if last > 0 {
                    GlyphButton(icon: "chevron.left", title: "上一页") {
                        requestedPage = max(0, page - 1)
                    }.disabled(page == 0)
                    Text("\(page + 1) / \(last + 1)").monospacedDigit().foregroundStyle(Ink.muted)
                        .accessibilityLabel("第 \(page + 1) 页，共 \(last + 1) 页")
                    GlyphButton(icon: "chevron.right", title: "下一页") {
                        requestedPage = min(last, page + 1)
                    }.disabled(page == last)
                }
            }.frame(height: 28)
            if devices.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: loading ? "hourglass" : "headphones")
                        .font(.system(size: 28, weight: .medium)).foregroundStyle(Ink.blue)
                    Text(loading ? "正在读取已连接的设备…" : status.isEmpty ? "暂无设备信息" : status)
                        .font(.system(size: 13, weight: .medium))
                        .multilineTextAlignment(.center).lineLimit(3)
                    if !loading {
                        Text("部分设备可能不提供电量信息")
                            .foregroundStyle(Ink.muted).font(.system(size: 11.5))
                    }
                }
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ForEach(devices.dropFirst(page * 4).prefix(4)) { device in
                        row(device)
                    }
                }.frame(maxHeight: .infinity, alignment: .top)
                HStack {
                    Text(status).lineLimit(1).help(status)
                    Spacer(minLength: 1)
                }.font(.system(size: 11)).foregroundStyle(Ink.muted).frame(height: 16)
            }
        }
        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 10)
        .frame(width: 358, height: 236)
        .card(tint: Ink.blue)
        .onChange(of: devices.map(\.id)) { _, _ in requestedPage = 0 }
    }

    private func row(_ device: PowerDevice) -> some View {
        let levels = device.levels.filter { (0...100).contains($0.percent) }
        return HStack(spacing: 8) {
            Image(systemName: device.symbol).foregroundStyle(Ink.blue)
                .font(.system(size: 16)).frame(width: 22)
            Text(verbatim: device.name).lineLimit(1).truncationMode(.middle)
                .font(.system(size: 12.5, weight: .medium)).help(device.name)
            Spacer(minLength: 1)
            if levels.isEmpty {
                Text("未报告电量").foregroundStyle(Ink.muted).font(.system(size: 11.5))
            } else if levels.count == 1, let level = levels.first {
                HStack(spacing: 6) {
                    Text(level.label).font(.system(size: 11)).foregroundStyle(Ink.muted)
                    if level.percent <= 20 {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.amber)
                    }
                    value(level)
                }.fixedSize()
            } else {
                HStack(spacing: 4) {
                    ForEach(levels.indices, id: \.self) { i in
                        VStack(spacing: 2) {
                            HStack(spacing: 2) {
                                if levels[i].percent <= 20 {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 9)).foregroundStyle(Ink.amber)
                                        .accessibilityHidden(true)
                                }
                                Text(levels[i].label).font(.system(size: 10.5)).foregroundStyle(Ink.muted)
                            }.lineLimit(1).minimumScaleFactor(0.85)
                            value(levels[i])
                        }.frame(width: 44)
                    }
                }.fixedSize()
            }
        }
        .frame(height: 42)
        .overlay(alignment: .top) { Rectangle().fill(Ink.rule).frame(height: 0.75) }
        .accessibilityElement(children: .combine)
    }

    private func value(_ level: PowerLevel) -> some View {
        Text("\(level.percent)%")
            .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(level.percent <= 20 ? Ink.amber : Ink.mint)
            .accessibilityLabel(level.percent <= 20 ? "低电量 \(level.percent)%" : "\(level.percent)%")
    }
}
