import SwiftUI
import Combine

enum SettingsRoute {
    case sources, page(DeckPage), system(SystemSection), today(TodaySection)
    case transfer(TransferSection, TransferModel)

    @MainActor func open(_ state: DeckState) {
        switch self {
        case .sources, .page(.settings):
            state.settingsSection = .sources
            state.page = .settings
        case .page(let page):
            state.page = page
        case .system(let section):
            state.systemSection = section
            state.page = .system
        case .transfer(let section, let model):
            if model.section != section { model.section = section }
            state.page = .transfer
        case .today(let section):
            state.todaySection = section
            state.page = .today
        }
    }
}

@MainActor
enum FeatureControls {
    static func pause(_ transfer: TransferModel) {
        guard !transfer.isDemo, transfer.monitoring else { return }
        transfer.setMonitoring(false)
    }

    static func disconnect(_ agenda: AgendaModel) {
        guard !agenda.isDemo else { return }
        agenda.disconnect()
    }
}

struct SettingsFeatures: View {
    @ObservedObject var model: DashboardModel
    let state: DeckState

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                MonitorFeature(model: model, state: state)
                DeviceFeature(power: model.power, state: state, enabled: model.sources.monitor || model.isDemo)
                TransferFeatures(transfer: model.transfer, state: state)
            }.padding(.horizontal, 10).frame(width: 278, height: 236).card(tint: Ink.mint)
            VStack(spacing: 0) {
                MusicFeature(music: model.music, state: state)
                CalendarFeature(agenda: model.agenda, state: state)
                WeatherFeature(weather: model.weather, state: state)
                InboxFeature(inbox: model.inbox, state: state)
            }.padding(.horizontal, 10).frame(width: 278, height: 236).card(tint: Ink.blue)
        }.id(model.isDemo)
    }
}

private struct FeatureRow: View {
    let name: String
    let symbol: String
    let tint: Color
    let status: String
    var first = false
    var action = "关闭"
    var stop: (() -> Void)? = nil
    let open: () -> Void

    var body: some View {
        HStack(spacing: 3) {
            Button(action: open) {
                HStack(spacing: 9) {
                    Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                        .foregroundStyle(tint).frame(width: 30, height: 30)
                        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        Text(status).font(.system(size: 11)).foregroundStyle(Ink.muted)
                            .lineLimit(1).minimumScaleFactor(0.88)
                    }
                    Spacer(minLength: 1)
                    Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold))
                }.padding(.horizontal, 6).frame(height: 46).contentShape(Rectangle())
            }
            .buttonStyle(DeckButtonStyle(tint: tint))
            .accessibilityLabel("\(name)，\(status)").accessibilityHint("打开\(name)")
            .help("打开\(name) · " + status)
            if let stop {
                Button(action: stop) {
                    Text(action).font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 8).frame(height: 28).fixedSize()
                }.buttonStyle(DeckButtonStyle(tint: Ink.amber, active: true))
                    .accessibilityLabel(action + name).help(action + name)
            }
        }
        .frame(height: 55)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(Ink.rule).frame(height: 0.75).padding(.horizontal, 6) }
        }
    }
}

private struct MonitorFeature: View {
    @ObservedObject var model: DashboardModel
    let state: DeckState

    var body: some View {
        let enabled = model.sources.monitor
        let status = model.isDemo ? "模拟采样" : !enabled ? "已关闭" : model.sampling ? "采样中" : "已开启 · 查看时采样"
        return FeatureRow(name: "系统监控", symbol: "waveform.path.ecg", tint: Ink.mint, status: status,
                          first: true, stop: enabled && !model.isDemo ? { model.sources.monitor = false } : nil) {
            SettingsRoute.system(.overview).open(state)
        }
    }
}

private struct DeviceFeature: View {
    @ObservedObject var power: DevicePowerModel
    let state: DeckState
    let enabled: Bool

    var body: some View {
        let status = !enabled ? "需先开启系统监控" : power.isLoading ? "正在读取" :
            power.updatedAt != nil || power.isDemo ? power.status : "进入设备页后按需读取"
        return FeatureRow(name: "设备电量", symbol: "headphones", tint: Ink.blue, status: status) {
            SettingsRoute.system(.devices).open(state)
        }
    }
}

private struct TransferFeatures: View {
    @ObservedObject var transfer: TransferModel
    let state: DeckState

    var body: some View {
        let history = transfer.isDemo ? "演示 · 不读取剪贴板" : transfer.monitoring ? "记录中" : "自动记录已关"
        FeatureRow(name: "剪贴板", symbol: "doc.on.clipboard", tint: Ink.apricot,
                   status: "\(history) · \(transfer.clips.count) 条",
                   action: "暂停", stop: transfer.monitoring && !transfer.isDemo ? { FeatureControls.pause(transfer) } : nil) {
            SettingsRoute.transfer(.clipboard, transfer).open(state)
        }
        FeatureRow(name: "文件中转", symbol: "tray.2", tint: Ink.purple,
                   status: "仅存引用 · \(transfer.files.count) 项") {
            SettingsRoute.transfer(.files, transfer).open(state)
        }
    }
}

private struct MusicFeature: View {
    let music: MediaModel
    let state: DeckState
    @State private var summary: Summary

    struct Summary: Equatable {
        let source: MediaSource?
        let playing: Bool
        let levels: Bool
        let demo: Bool

        var status: String {
            if demo { return playing ? "模拟播放" : "演示 · 已暂停" }
            guard let source else { return "未连接" }
            return source.title + (playing ? " · 播放中" : " · 未播放") + (levels ? " · 电平开" : "")
        }
    }

    init(music: MediaModel, state: DeckState) {
        self.music = music
        self.state = state
        _summary = State(initialValue: Summary(source: music.source, playing: music.isPlaying,
                                               levels: music.levelsEnabled, demo: music.isDemo))
    }

    var body: some View {
        FeatureRow(name: "音乐", symbol: "music.note", tint: Ink.purple, status: summary.status, first: true,
                   action: "断开", stop: summary.source != nil && !summary.demo ? { music.disconnect() } : nil) {
            SettingsRoute.page(.music).open(state)
        }
        // Avoid subscribing to playback position, lyric and meter updates.
        .onReceive(Publishers.CombineLatest4(music.$source, music.$isPlaying, music.$levelsEnabled, music.$isDemo)
            .map(Summary.init).removeDuplicates()) { value in
                if summary != value { summary = value }
            }
    }
}

private struct CalendarFeature: View {
    @ObservedObject var agenda: AgendaModel
    let state: DeckState
    var body: some View {
        let status = agenda.isDemo ? "演示 · 使用模拟日程" : agenda.isLoading ? "连接或读取中" :
            agenda.connected ? "已连接 · 仅读取" : "未连接"
        return FeatureRow(name: "日历", symbol: "calendar", tint: Ink.apricot, status: status, action: "断开",
                          stop: (agenda.connected || agenda.isLoading) && !agenda.isDemo ? { FeatureControls.disconnect(agenda) } : nil) {
            SettingsRoute.today(.calendar).open(state)
        }
    }
}

private struct WeatherFeature: View {
    @ObservedObject var weather: WeatherModel
    let state: DeckState
    var body: some View {
        let canClear = weather.city != nil || !weather.cities.isEmpty || weather.isLoading
        let status = weather.isDemo ? (weather.report == nil ? "演示 · 未选城市" : "模拟预报") : weather.isLoading ? "正在查询" : weather.isStale ? "预报已过期" :
            weather.report != nil ? "已选城市 · 不定位" : canClear ? weather.status : "未选城市 · 不定位"
        return FeatureRow(name: "天气", symbol: "cloud.sun", tint: Ink.blue, status: status, action: "清除",
                          stop: canClear && !weather.isDemo ? { weather.clear() } : nil) {
            SettingsRoute.today(.weather).open(state)
        }
    }
}

private struct InboxFeature: View {
    @ObservedObject var inbox: InboxModel
    let state: DeckState
    var body: some View {
        let mode = inbox.isDemo ? "模拟通知" : inbox.systemEnabled ? "横幅已开" : "仅应用内"
        return FeatureRow(name: "通知", symbol: "bell", tint: Ink.amber, status: "\(mode) · \(inbox.pending.count) 条待发",
                          action: "关横幅", stop: inbox.systemEnabled && !inbox.isDemo ? { inbox.disableSystem() } : nil) {
            SettingsRoute.today(.notifications).open(state)
        }
    }
}
