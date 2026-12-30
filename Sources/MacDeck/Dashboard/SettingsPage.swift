import SwiftUI

struct SettingsPage: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var state: DeckState

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                tab(.sources, "数据源", "slider.horizontal.3")
                tab(.features, "功能", "square.grid.2x2")
                tab(.about, "关于", "info.circle")
                Spacer(minLength: 4)
                Toggle(isOn: $model.isDemo) {
                    Text("演示模式").font(.system(size: 12, weight: .medium))
                }.toggleStyle(DeckSwitch())
                    .frame(width: 97)
                    .help("进入演示会断开音乐、日历并清除天气，剪贴板记录需手动重启")
            }.frame(height: 32)
            switch state.settingsSection {
            case .sources: sources
            case .features: SettingsFeatures(model: model, state: state)
            case .about: SettingsAbout(state: state)
            }
        }
    }

    private func tab(_ value: SettingsSection, _ title: String, _ icon: String) -> some View {
        let selected = state.settingsSection == value
        return Button { state.settingsSection = value } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
            }.font(.system(size: 12.5, weight: .semibold)).padding(.horizontal, 12).frame(height: 32)
        }.buttonStyle(DeckButtonStyle(tint: selected ? Ink.mint : .white, active: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var sources: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.isDemo ? "模拟数据" : "接入状态").font(.system(size: 14, weight: .semibold))
                Rectangle().fill(Ink.rule).frame(height: 1).padding(.vertical, 5)
                option("Codex 账号查询", $model.sources.codex, quotaStatus(.codex))
                option("Claude 状态栏", $model.sources.claude, quotaStatus(.claude))
                option("接收会话事件", $model.sources.sessions, sessionStatus)
                option("系统监控", $model.sources.monitor, model.isDemo ? "模拟采样" : model.sources.monitor ? "进入系统页时采样" : "已关闭")
            }
            .padding(.horizontal, 15)
            .frame(width: 210, height: 236)
            .card()

            VStack(alignment: .leading, spacing: 6) {
                Text("本机接入").font(.system(size: 14, weight: .semibold))
                Text(instructions)
                    .foregroundStyle(Ink.muted).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(AIProvider.allCases, id: \.self) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            ProviderGlyph(provider: p, size: 23)
                            Text(p.title).fontWeight(.semibold)
                            Spacer(minLength: 1)
                            command(p, false)
                            command(p, true)
                        }
                        Text(hookStatus(p)).font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(model.lastSessionEventAt[p] != nil ? p.accent : Ink.muted)
                            .padding(.leading, 28)
                    }
                }
                Rectangle().fill(Ink.rule).frame(height: 1)
                Text(model.isDemo ? "演示中无法复制命令。退出演示后即可配置真实数据源。" :
                     "在终端运行命令并确认，再重启工具。Codex 需在 /hooks 中信任钩子。关闭开关仅停止接收，卸载请运行移除命令。")
                    .font(.system(size: 11.5)).lineSpacing(2).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 15).padding(.top, 12)
            .frame(width: 346, height: 236, alignment: .topLeading)
            .card(tint: Ink.blue)
        }
    }

    private var instructions: String {
        if let issue = model.quotas[.codex]?.issue, issue != .partial && issue != .waiting {
            return issue.guidance + "\n下方安装命令用于会话和 Claude 状态栏。"
        }
        return "Codex 查额度只需开启账号查询。会话提醒需安装 Hooks，Claude 安装命令也会接入状态栏。"
    }

    private func quotaStatus(_ provider: AIProvider) -> String {
        guard model.isDemo || model.sources.enabled(provider) else { return "已关闭" }
        if provider == .codex && model.refreshing { return "已启用 · 读取中" }
        if provider == .claude && model.listenerError != nil { return "已启用 · 通道异常" }
        guard let quota = model.quotas[provider] else { return "已启用 · 等待数据" }
        let time = DeckClock.stamp(quota.updatedAt, now: model.now)
        if model.stale(provider) { return "已过期 · \(time)" }
        if let issue = quota.issue { return issue.title + " · " + time }
        return "已收到 · \(time)"
    }

    private var sessionStatus: String {
        guard model.isDemo || model.sources.sessions else { return "已关闭" }
        if model.listenerError != nil { return "已启用 · 通道异常" }
        return model.lastSessionEventAt.isEmpty ? "已启用 · 等待上报" : "\(model.lastSessionEventAt.count) 个工具已上报"
    }

    private func hookStatus(_ provider: AIProvider) -> String {
        guard model.isDemo || model.sources.sessions else { return "Hooks · 未开启接收" }
        if model.listenerError != nil { return "Hooks · 通道异常" }
        guard let event = model.lastSessionEventAt[provider] else { return "Hooks · 已启用，等待首次上报" }
        return "Hooks · 最近上报 " + DeckClock.stamp(event, now: model.now)
    }

    @ViewBuilder
    private func option(_ title: String, _ binding: Binding<Bool>, _ status: String) -> some View {
        let label = VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 12, weight: .medium))
            Text(status).font(.system(size: 10.5)).foregroundStyle(Ink.muted)
                .minimumScaleFactor(0.85).lineLimit(1)
        }
        if model.isDemo {
            label.frame(height: 44)
        } else {
            Toggle(isOn: binding) { label }
                .toggleStyle(DeckSwitch())
                .accessibilityLabel(title + "，" + status)
                .frame(height: 44)
        }
    }

    private func command(_ p: AIProvider, _ remove: Bool) -> some View {
        let label = remove ? "复制移除命令" : "复制安装命令"
        return Button { model.copySetup(p, remove: remove) } label: {
            Text(label).font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 7).frame(height: 28)
        }
        .buttonStyle(DeckButtonStyle(tint: remove ? Ink.muted : p.accent, active: true))
        .disabled(model.isDemo)
        .help(model.isDemo ? "请先退出演示" : p.title + " · " + label)
        .accessibilityLabel(p.title + "，" + label)
    }
}

private struct DeckSwitch: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 2) {
                configuration.label
                Spacer(minLength: 1)
                Capsule().fill(configuration.isOn ? Ink.mint : Color.white.opacity(0.24))
                    .frame(width: 32, height: 19)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn ? Ink.backdrop : .white)
                            .frame(width: 15, height: 15).padding(2)
                    }
                    .overlay(Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.75 : 0.1)))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isOn)
            }
            .frame(maxHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "开启" : "关闭")
    }
}
