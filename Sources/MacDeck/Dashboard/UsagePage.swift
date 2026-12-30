import SwiftUI

struct UsagePage: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var state: DeckState

    var body: some View {
        HStack(spacing: 12) {
            ForEach(AIProvider.allCases, id: \.self) { p in
                QuotaCard(model: model, state: state, provider: p)
            }
        }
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
    private var enabled: Bool { model.isDemo || model.sources.enabled(provider) }
    private var stale: Bool { model.stale(provider) }
    private var loading: Bool { codex && model.refreshing }
    private var windows: [AIWindow] { stale ? [] : model.windows(provider) }
    private var stamp: String { quota.map { DeckClock.stamp($0.updatedAt, now: model.now) } ?? "" }
    private var status: String {
        if !enabled { return "未接入" }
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
                if enabled && !loading && (quota?.issue != nil || stale) {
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
            if enabled {
                readings.frame(height: 126)
                Rectangle().fill(Ink.rule).frame(height: 1)
                Group {
                    if codex {
                        TokenTrend(week: TokenWeek(stale ? nil : quota, now: model.now),
                                   message: windows.isEmpty ? nil : quota?.message)
                    } else {
                        context
                    }
                }
                .frame(height: 85)
                .padding(.top, 8)
            } else {
                onboarding
            }
        }
        .padding(14)
        .frame(width: 278, height: 278)
        .card(tint: provider.accent)
    }

    private var onboarding: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Text(codex ? "查看额度与近 7 日用量" : "跟踪额度与上下文")
                .font(.system(size: 15, weight: .semibold))
                .padding(.bottom, 9)
            Text(codex ? "使用本机已登录的 Codex 账号。\n每 5 分钟更新额度和 Token 趋势。" : "接入 Claude Code 终端状态栏。\n收到新响应后显示额度和上下文用量。")
                .font(.system(size: 12.5)).lineSpacing(4).foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                if codex { model.sources.codex = true }
                else { SettingsRoute.sources.open(state) }
            } label: {
                HStack {
                    Text(codex ? "连接 Codex" : "查看接入步骤")
                    Spacer()
                    Image(systemName: "arrow.right")
                }
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 13).frame(height: 36)
            }
            .buttonStyle(DeckButtonStyle(tint: provider.accent, active: true))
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
        let diameter: CGFloat = dense ? 26 : 32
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
        .frame(height: dense ? 38 : 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(window.title)，剩余 \(Int(value.rounded()))%，\(countdown(window.resetsAt))")
        .help(window.title + " · " + (window.resetsAt?.formatted(date: .abbreviated, time: .shortened) ?? "重置时间未知"))
    }

    private var context: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("当前上下文 Token").foregroundStyle(Ink.muted)
                Spacer()
                TokenValue(count: stale ? nil : quota?.sessionTokens)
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
