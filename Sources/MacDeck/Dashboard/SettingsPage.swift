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

    private var management: AgentPages {
        AgentPages(model.usageAgents, index: state.usageSettingsPage, size: 3)
    }

    @ViewBuilder private var sources: some View {
        if state.addingAgent && !model.isDemo {
            AgentChoices(model: model, state: state)
        } else {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Text(model.isDemo ? "演示智能体" : "智能体")
                            .font(.system(size: 14, weight: .semibold))
                        if management.count > 1 {
                            AgentPager(page: management) {
                                state.selectUsageSettingsPage($0, count: management.count)
                            }
                        }
                        Spacer(minLength: 0)
                        if !model.isDemo {
                            Button {
                                state.forInteraction()
                                state.addingAgent = true
                            } label: {
                                Label("添加智能体", systemImage: "plus")
                                    .padding(.horizontal, 8).frame(height: 28)
                            }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
                        }
                    }.frame(height: 30)
                    Rectangle().fill(Ink.rule).frame(height: 1).padding(.vertical, 6)
                    VStack(spacing: 0) {
                        if management.items.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "chart.pie").font(.system(size: 21)).foregroundStyle(Ink.mint)
                                Text("还没有智能体").font(.system(size: 13, weight: .medium))
                                Text("添加后即可在用量页查看额度").foregroundStyle(Ink.muted)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        ForEach(management.items) { agent in row(agent) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    Rectangle().fill(Ink.rule).frame(height: 1).padding(.top, 5)
                    HStack(spacing: 12) {
                        option("接收会话", $model.sources.sessions, sessionStatus)
                        option("系统监控", $model.sources.monitor, model.isDemo ? "模拟采样" : model.sources.monitor ? "按需采样" : "已关闭")
                    }
                }
                .padding(.horizontal, 13).padding(.vertical, 9)
                .frame(width: 281, height: 236)
                .card()

                VStack(alignment: .leading, spacing: 6) {
                    Text("会话与状态栏").font(.system(size: 14, weight: .semibold))
                    Text(instructions)
                        .font(.system(size: 11.5)).foregroundStyle(Ink.muted).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(AIProvider.allCases, id: \.self) { p in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                ProviderGlyph(provider: p, size: 21)
                                Text(p.title).fontWeight(.semibold)
                                Spacer(minLength: 1)
                                command(p, false)
                                command(p, true)
                            }
                            Text(hookStatus(p)).font(.system(size: 11)).monospacedDigit()
                                .foregroundStyle(model.lastSessionEventAt[p] != nil ? p.accent : Ink.muted)
                                .padding(.leading, 25)
                        }
                    }
                    Rectangle().fill(Ink.rule).frame(height: 1)
                    Text(model.isDemo ? "演示中无法复制命令。退出演示后即可配置真实数据源。" :
                         "在终端执行并确认，重启工具后在 Codex 的\n/hooks 中信任钩子。停止接收不会卸载钩子。")
                        .font(.system(size: 11)).lineSpacing(2).foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .frame(width: 275, height: 236, alignment: .leading)
                .card(tint: Ink.blue)
            }
        }
    }

    private func row(_ agent: UsageAgent) -> some View {
        HStack(spacing: 7) {
            AgentGlyph(agent: agent, size: 25)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).help(agent.name)
                Text(status(agent)).font(.system(size: 10.5)).foregroundStyle(Ink.muted)
                    .lineLimit(1).minimumScaleFactor(0.85).help(status(agent))
            }
            Spacer(minLength: 1)
            if !model.isDemo {
                if case .custom(let item) = agent {
                    GlyphButton(icon: "pencil", title: "编辑「" + agent.name + "」") {
                        AgentEditor.edit(item, model: model, state: state)
                    }
                }
                GlyphButton(icon: "minus.circle", title: "移除「" + agent.name + "」") {
                    AgentEditor.remove(agent, model: model, state: state)
                }
            }
        }.frame(height: 42)
    }

    private func status(_ agent: UsageAgent) -> String {
        switch agent {
        case .builtin(let p): return quotaStatus(p)
        case .custom(let item):
            if let message = model.customSnapshots[item.id]?.valid(at: model.now).message { return message }
            let label = item.fileURL == nil ? "手动录入" : "本地 JSON"
            return label + (model.remaining(agent).map { " · 剩余 " + UsageAgent.percent($0) } ?? " · 读取中")
        }
    }

    private var instructions: String {
        if let issue = model.quotas[.codex]?.issue, issue != .partial && issue != .waiting {
            return issue.guidance + "\n下方安装命令用于会话和 Claude 状态栏。"
        }
        return "添加 Codex 后自动查询额度。会话需安装钩子，Claude 命令也会接入状态栏。"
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
            Text(remove ? "复制移除" : "复制安装").font(.system(size: 11, weight: .medium))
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
