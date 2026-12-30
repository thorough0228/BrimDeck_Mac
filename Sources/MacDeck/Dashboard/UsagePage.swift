import SwiftUI

struct UsagePage: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var state: DeckState

    var body: some View {
        let page = AgentPages(model.usageAgents, index: state.usagePage)
        if page.items.isEmpty {
            empty
        } else {
            HStack(spacing: 12) {
                ForEach(page.items) { item in
                    switch item {
                    case .builtin(let provider):
                        QuotaCard(model: model, state: state, provider: provider, wide: page.items.count == 1)
                    case .custom(let agent):
                        CustomCard(model: model, state: state, agent: agent, wide: page.items.count == 1)
                    }
                }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.pie.fill").font(.system(size: 24, weight: .medium))
                .foregroundStyle(Ink.mint).frame(width: 48, height: 48)
                .background(Ink.mint.opacity(0.12), in: Circle())
            Text("添加第一个智能体").font(.system(size: 19, weight: .semibold))
            Text("连接 Codex 或 Claude Code，也可以手动录入额度或选择本地 JSON 文件。")
                .foregroundStyle(Ink.muted).font(.system(size: 12.5))
            Button {
                state.forInteraction()
                SettingsRoute.sources.open(state)
                state.addingAgent = true
            } label: {
                Label("添加智能体", systemImage: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 17).frame(height: 35)
            }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true)).padding(.top, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).card(tint: Ink.mint)
    }
}

struct ProviderGlyph: View {
    let provider: AIProvider
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: provider.symbol)
            .font(.system(size: size * 0.49, weight: .bold))
            .foregroundStyle(provider.accent)
            .frame(width: size, height: size)
            .background(provider.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.31))
            .accessibilityHidden(true)
    }
}

private struct QuotaCard: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var state: DeckState
    let provider: AIProvider
    private var codex: Bool { provider == .codex }
    private var quota: AIQuota? { model.quotas[provider] }
    let wide: Bool
    private var stale: Bool { model.stale(provider) }
    private var loading: Bool { codex && model.refreshing }
    private var windows: [AIWindow] { stale ? [] : model.windows(provider) }
    private var stamp: String { quota.map { DeckClock.stamp($0.updatedAt, now: model.now) } ?? "" }
    private var status: String {
        if loading { return "读取中…" }
        if stale { return "已过期" }
        if let issue = quota?.issue { return issue.title }
        if quota == nil { return codex ? "等待读取" : "等待上报" }
        return stamp
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ProviderGlyph(provider: provider)
                Text(provider.title).font(.system(size: 16, weight: .semibold))
                Spacer(minLength: 2)
                if !loading && (quota?.issue != nil || stale) {
                    if codex && !windows.isEmpty {
                        Text(stamp).foregroundStyle(Ink.muted).monospacedDigit()
                    }
                    Button { SettingsRoute.sources.open(state) } label: {
                        HStack(spacing: 3) {
                            Text(status)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        }.padding(.horizontal, 6).frame(height: 25)
                    }
                    .buttonStyle(DeckButtonStyle(tint: Ink.amber, active: true))
                    .help((quota?.message ?? status) + " · 查看接入设置")
                    .accessibilityHint("查看接入设置")
                } else {
                    Text(status).monospacedDigit().foregroundStyle(Ink.muted)
                        .help(quota?.updatedAt.formatted(date: .abbreviated, time: .standard) ?? status)
                }
            }
            .font(.system(size: 11.5, weight: .medium))
            .frame(height: 30)
            if wide {
                HStack(spacing: 20) {
                    if windows.count == 1, let item = windows.first {
                        LargeRing(value: item.remainingPercent, tint: provider.accent,
                                  title: item.title, detail: countdown(item.resetsAt))
                            .frame(width: 226)
                    } else {
                        readings.frame(width: 226)
                    }
                    Rectangle().fill(Ink.rule).frame(width: 1)
                    VStack(alignment: .leading, spacing: 15) {
                        Text(codex ? "近 7 日用量" : "当前会话")
                            .font(.system(size: 14, weight: .semibold))
                        detail
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 174).padding(.top, 18)
            } else {
                readings.frame(height: 126)
                Rectangle().fill(Ink.rule).frame(height: 1)
                detail.frame(height: 85).padding(.top, 8)
            }
        }
        .padding(wide ? 20 : 14)
        .frame(width: wide ? 568 : 278, height: 278)
        .card(tint: provider.accent)
    }

    @ViewBuilder
    private var detail: some View {
        if codex {
            TokenTrend(week: TokenWeek(stale ? nil : quota, now: model.now),
                       message: windows.isEmpty ? nil : quota?.message, wide: wide)
        } else {
            context
        }
    }

    private var readings: some View {
        VStack(spacing: windows.count == 3 ? 2 : 8) {
            if windows.isEmpty {
                Text(emptyMessage)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineSpacing(2).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if !loading {
                    Button { SettingsRoute.sources.open(state) } label: {
                        Label("接入设置", systemImage: "slider.horizontal.3")
                            .padding(.horizontal, 10).frame(height: 28)
                    }.buttonStyle(DeckButtonStyle(tint: provider.accent, active: true))
                }
            } else {
                ForEach(Array(windows.enumerated()), id: \.offset) { _, item in
                    meter(item)
                }
                if windows.count == 1, let message = quota?.message, !codex || quota?.dailyTokens.isEmpty == false {
                    Text(message).foregroundStyle(Ink.muted).font(.system(size: 11.5))
                        .lineLimit(2).help(message)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyMessage: String {
        if loading { return "正在读取 Codex 账号额度…" }
        let detail = stale ? (codex ? "额度已过期，请刷新 Codex" : "等待 Claude Code 再次上报")
            : (quota?.message ?? quota?.issue?.guidance ?? (codex ? "暂无额度，请刷新 Codex" : "等待终端状态栏上报，请在工具中发起会话。"))
        return codex && quota != nil ? "\(detail)\n上次查询 \(stamp)" : detail
    }

    private func countdown(_ reset: Date?) -> String {
        guard let reset else { return "重置时间未知" }
        let minutes = max(1, Int(ceil(reset.timeIntervalSince(model.now) / 60)))
        if minutes >= 1440 { return "\(minutes / 1440) 天 \(minutes / 60 % 24) 时后重置" }
        if minutes >= 60 { return "\(minutes / 60) 时 \(minutes % 60) 分后重置" }
        return "\(minutes) 分钟后重置"
    }

    private func meter(_ window: AIWindow) -> some View {
        let value = window.remainingPercent
        let low = value <= 10
        let color = low ? Ink.red : provider.accent
        let dense = windows.count == 3
        let diameter: CGFloat = wide ? (dense ? 34 : 42) : (dense ? 26 : 32)
        return HStack(spacing: 11) {
            ZStack {
                Circle().stroke(.white.opacity(0.13), lineWidth: 4)
                Circle().trim(from: 0, to: value / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if low {
                    Image(systemName: "exclamationmark").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(color)
                }
            }
            .frame(width: diameter, height: diameter)
            .padding(.leading, 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(window.title).font(.system(size: 12.5, weight: .semibold))
                Text(countdown(window.resetsAt)).foregroundStyle(Ink.muted).font(.system(size: 11))
            }
            Spacer(minLength: 0)
            Text(String(format: "%.0f%%", value))
                .foregroundStyle(color).font(.system(size: dense ? 19 : 23, weight: .semibold, design: .rounded))
                .monospacedDigit().fixedSize()
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(height: wide ? (dense ? 51 : 63) : (dense ? 38 : 48))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(window.title)，剩余 \(Int(value.rounded()))%，\(countdown(window.resetsAt))")
        .help(window.title + " · " + (window.resetsAt?.formatted(date: .abbreviated, time: .shortened) ?? "重置时间未知"))
    }

    private var context: some View {
        VStack(alignment: .leading, spacing: wide ? 14 : 7) {
            HStack {
                Text("当前上下文 Token").foregroundStyle(Ink.muted)
                Spacer()
                TokenValue(count: stale ? nil : quota?.sessionTokens, size: wide ? 29 : 17)
            }
            HStack {
                Label("终端状态栏", systemImage: "terminal")
                Spacer()
                Text(quota == nil ? "未收到上报" : "最近上报 \(stamp)").monospacedDigit()
            }
            Text(stale ? "上报已超过 15 分钟，等待新响应。" :
                    quota?.sessionTokens == nil ? "暂未收到上下文用量。" : "仅统计最近一次响应的上下文。")
                .font(.system(size: 11))
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Ink.muted)
        .help("Claude Code 状态栏中的上下文用量与订阅额度分别统计。")
    }
}

private struct LargeRing: View {
    let value: Double?
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        let color = (value ?? 100) <= 10 ? Ink.red : tint
        VStack(spacing: 14) {
            ZStack {
                Circle().stroke(.white.opacity(0.105), style: StrokeStyle(lineWidth: 10, dash: value == nil ? [4, 5] : []))
                if let value, value > 0 {
                    Circle().trim(from: 0, to: value / 100)
                        .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 2) {
                    Text(value.map(UsageAgent.percent) ?? "—")
                        .font(.system(size: 29, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.65).frame(maxWidth: 100)
                        .foregroundStyle(value == nil ? Ink.muted : color)
                    Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.muted)
                }
            }.frame(width: 118, height: 118)
            if !detail.isEmpty {
                Text(detail).font(.system(size: 11.5, weight: .medium)).lineLimit(2)
                    .multilineTextAlignment(.center).foregroundStyle(Ink.muted)
            }
        }.accessibilityElement(children: .combine)
    }
}

struct AgentGlyph: View {
    let agent: UsageAgent
    var size: CGFloat = 30

    var body: some View {
        switch agent {
        case .builtin(let provider): ProviderGlyph(provider: provider, size: size)
        case .custom:
            Text(String(agent.name.prefix(1)).uppercased()).font(.system(size: size * 0.54, weight: .bold))
                .foregroundStyle(Ink.purple).frame(width: size, height: size)
                .background(Ink.purple.opacity(0.13), in: RoundedRectangle(cornerRadius: size * 0.3))
                .accessibilityHidden(true)
        }
    }
}

private struct CustomCard: View {
    @ObservedObject var model: DashboardModel
    let state: DeckState
    let agent: CustomUsageAgent
    let wide: Bool

    private var manual: Bool { agent.fileURL == nil }
    private var readout: CustomUsageSnapshot? { model.customSnapshots[agent.id]?.valid(at: model.now) }
    private var value: Double? { model.remaining(.custom(agent)) }
    private var detail: String {
        if manual { return wide ? "" : "手动录入" }
        if let message = readout?.message { return message }
        if let reset = readout?.resetsAt { return "重置时间 " + DeckClock.stamp(reset, now: model.now) }
        if let updated = readout?.updatedAt { return "文件更新于 " + DeckClock.stamp(updated, now: model.now) }
        return "正在读取本地文件…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                AgentGlyph(agent: .custom(agent))
                Text(agent.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    .truncationMode(.tail).help(agent.name)
                Spacer(minLength: 2)
                if !wide || !manual {
                    Button { AgentEditor.edit(agent, model: model, state: state) } label: {
                        Label("编辑", systemImage: "pencil").padding(.horizontal, 8).frame(height: 26)
                    }.buttonStyle(DeckButtonStyle(tint: Ink.purple, active: true)).fixedSize()
                }
            }.frame(height: 30)
            if wide {
                HStack(spacing: 20) {
                    LargeRing(value: value, tint: Ink.purple, title: "剩余额度", detail: detail).frame(width: 226)
                    Rectangle().fill(Ink.rule).frame(width: 1)
                    VStack(alignment: .leading, spacing: 14) {
                        Label(manual ? "手动录入" : "本地 JSON", systemImage: manual ? "pencil.line" : "doc.text")
                            .font(.system(size: 14, weight: .semibold))
                        if manual {
                            Text("额度变化后，请在这里更新剩余百分比。")
                                .foregroundStyle(Ink.muted).lineSpacing(3)
                            Button { AgentEditor.edit(agent, model: model, state: state) } label: {
                                Label("更新剩余额度", systemImage: "slider.horizontal.3")
                                    .padding(.horizontal, 10).frame(height: 30)
                            }.buttonStyle(DeckButtonStyle(tint: Ink.purple, active: true))
                        } else {
                            fileDetails
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 174).padding(.top, 18)
            } else {
                Spacer()
                if manual {
                    LargeRing(value: value, tint: Ink.purple, title: "剩余额度", detail: detail)
                        .frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 9) {
                        Text("剩余额度").fontWeight(.medium)
                        Spacer()
                        Text(value.map(UsageAgent.percent) ?? "—")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle((value ?? 100) <= 10 ? Ink.red : Ink.purple)
                    }
                    Text(detail).lineLimit(2).foregroundStyle(readout?.message == nil ? Ink.muted : Ink.amber)
                        .padding(.top, 5)
                    Rectangle().fill(Ink.rule).frame(height: 1).padding(.vertical, 14)
                    fileDetails
                }
                Spacer()
            }
        }.padding(wide ? 20 : 14).frame(width: wide ? 568 : 278, height: 278).card(tint: Ink.purple)
    }

    private var fileDetails: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(agent.fileURL?.lastPathComponent ?? "本地 JSON").lineLimit(1).truncationMode(.middle)
            HStack { Text("今日 Token"); Spacer(); TokenValue(count: readout?.todayTokens) }
            HStack { Text("近 7 日合计"); Spacer(); TokenValue(count: readout?.weekTokens) }
        }.foregroundStyle(Ink.muted)
    }
}
