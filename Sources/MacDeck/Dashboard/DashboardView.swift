import SwiftUI

enum DeckClock {
    static func stamp(_ date: Date, now: Date) -> String {
        let day = Calendar.current.dateComponents([.month, .day], from: date)
        return (Calendar.current.isDate(date, inSameDayAs: now) ? "" : "\(day.month ?? 0)/\(day.day ?? 0) ") + time(date)
    }

    static func time(_ date: Date, seconds: Bool = false) -> String {
        let time = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0)
            + (seconds ? String(format: ":%02d", time.second ?? 0) : "")
    }
}

enum Ink {
    static let backdrop = Color(red: 0.031, green: 0.035, blue: 0.046)
    static let surface = Color(red: 0.091, green: 0.098, blue: 0.116)
    static let muted = Color(red: 0.71, green: 0.74, blue: 0.79)
    static let mint = Color(red: 0.38, green: 0.9, blue: 0.74)
    static let amber = Color(red: 1, green: 0.77, blue: 0.38)
    static let apricot = Color(red: 1, green: 0.624, blue: 0.44)
    static let blue = Color(red: 0.47, green: 0.73, blue: 1)
    static let purple = Color(red: 0.73, green: 0.65, blue: 1)
    static let rule = Color.white.opacity(0.1)
    static let red = Color(red: 1, green: 0.42, blue: 0.43)
}

extension AIProvider {
    var accent: Color { self == .codex ? Ink.mint : Ink.apricot }
    var symbol: String { self == .codex ? "chevron.left.forwardslash.chevron.right" : "asterisk" }
}

extension View {
    func card(tint: Color = .clear) -> some View {
        modifier(CardSurface(tint: tint))
    }
}

private struct CardSurface: ViewModifier {
    let tint: Color
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let rounded = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return content.background {
            rounded.fill(Ink.surface)
                .overlay(rounded.fill(LinearGradient(colors: [tint.opacity(0.10), .clear],
                                                      startPoint: .topLeading, endPoint: .center)))
                .overlay(rounded.strokeBorder(Color.white.opacity(contrast == .increased ? 0.56 : 0.10), lineWidth: 0.75))
        }
    }
}

struct DeckButtonStyle: ButtonStyle {
    var tint: Color = .white
    var active = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .foregroundStyle(active || hovered ? tint : Ink.muted)
            .background {
                let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                shape.fill(tint.opacity(active ? (hovered ? 0.21 : 0.135) : (hovered ? 0.09 : 0)))
                    .overlay(shape.strokeBorder(tint.opacity(contrast == .increased ? 0.6 : active ? 0.13 : 0), lineWidth: 0.75))
            }
            .opacity(enabled ? (configuration.isPressed ? 0.55 : 1) : 0.62)
            .onHover { hovered = $0 }
    }
}

struct GlyphButton: View {
    let icon: String
    let title: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(DeckButtonStyle(tint: active ? Ink.mint : .white, active: active))
        .accessibilityLabel(title)
        .help(title)
    }
}

extension DeckPage {
    static let navigationOrder: [Self] = [
        .usage, .sessions, .system, .devices, .music, .transfer, .planner, .weather, .notifications, .settings
    ]
    var shortcut: KeyEquivalent { KeyEquivalent(Character(shortcutDigit)) }
    var label: String { menuTitle }

    var icon: String {
        switch self {
        case .usage: "chart.pie.fill"
        case .sessions: "terminal"
        case .system: "waveform.path.ecg"
        case .devices: "battery.75percent"
        case .settings: "gearshape"
        case .music: "music.note"
        case .transfer: "tray.2"
        case .planner: "calendar"
        case .weather: "cloud.sun"
        case .notifications: "bell"
        }
    }
}

struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var state: DeckState

    var body: some View {
        VStack(spacing: 10) {
            header.frame(height: 38).zIndex(1)
            Group {
                switch state.page {
                case .usage: UsagePage(model: model, state: state)
                case .sessions: SessionPage(model: model, state: state)
                case .system: SystemPage(model: model, state: state)
                case .settings: SettingsPage(model: model, state: state)
                case .music: MusicPage(music: model.music, state: state)
                case .transfer:
                    TransferPage(transfer: model.transfer, state: state)
                        .id(model.isDemo)
                case .devices:
                    DeviceOverview(power: model.power, history: model.systemHistory).id(model.isDemo)
                case .planner:
                    PlannerPage(planner: model.planner, agenda: model.agenda, drafts: model.drafts, state: state).id(model.isDemo)
                case .weather:
                    WeatherDashboard(weather: model.weather, state: state).id(model.isDemo)
                case .notifications:
                    NotificationsDashboard(inbox: model.inbox, state: state).id(model.isDemo)
                }
            }
            .frame(width: 568, height: 278)
            footer.frame(height: 28)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 600, height: 388)
        .foregroundStyle(Color.white)
        .background(Ink.backdrop)
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.white.opacity(0.13), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .environment(\.colorScheme, .dark)
        .font(.system(size: 12))
        .buttonStyle(.plain)
        .onAppear {
            model.watchDashboard(state, mounted: true)
            model.watchSystem(state, state.page == .system || state.page == .devices)
            model.watchMusic(state, mounted: true)
        }
        .onChange(of: state.page) { _, page in
            if page != .settings && state.addingAgent { state.addingAgent = false }
            model.watchDashboard(state, mounted: true)
            model.watchSystem(state, page == .system || page == .devices)
            model.watchMusic(state, mounted: true)
        }
        .onChange(of: state.expanded) { _, active in
            if !active && state.hoveredPage != nil { state.hoveredPage = nil }
            model.watchDashboard(state, mounted: true)
            model.watchSystem(state, state.page == .system || state.page == .devices)
            model.watchMusic(state, mounted: true)
        }
        .onChange(of: state.plannerDate) { _, _ in
            if state.page == .planner { model.watchDashboard(state, mounted: true) }
        }
        .onChange(of: state.settingsSection) { _, section in
            if section != .sources && state.addingAgent { state.addingAgent = false }
            model.watchDashboard(state, mounted: true)
        }
        .onDisappear {
            model.watchDashboard(state, mounted: false)
            model.watchSystem(state, false)
            model.watchMusic(state, mounted: false)
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Image(systemName: "rectangle.topthird.inset.filled")
                .foregroundStyle(Ink.mint).font(.system(size: 17, weight: .semibold))
                .frame(width: 36).accessibilityLabel("MacDeck").help("MacDeck")
            Spacer().frame(width: 12)
            ForEach(DeckPage.navigationOrder, id: \.self) { page in
                if page == .notifications {
                    NotificationTab(inbox: model.inbox, state: state)
                } else {
                    PageTab(page: page, state: state, count: page == .sessions ? model.waiting : 0)
                }
            }
            Spacer().frame(width: 12)
            GlyphButton(icon: state.pinned ? "pin.fill" : "pin", title: state.pinned ? "取消固定" : "固定面板",
                        active: state.pinned) { state.pinned.toggle() }
            Spacer().frame(width: 2)
            GlyphButton(icon: "xmark", title: "收起面板") { state.onClose() }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if model.isDemo {
                Button { model.isDemo = false } label: {
                    Label("退出演示", systemImage: "play.rectangle")
                        .padding(.horizontal, 8).frame(height: 23)
                }
                .buttonStyle(DeckButtonStyle(tint: Ink.amber, active: true))
            }
            if state.page == .music {
                MusicFooter(music: model.music) { model.isDemo = true }
            } else if state.page == .transfer {
                TransferFooter(transfer: model.transfer) { model.isDemo = true }
            } else if state.page == .planner {
                PlannerFooter(planner: model.planner, agenda: model.agenda, state: state)
            } else if state.page == .weather {
                WeatherFooter(weather: model.weather)
            } else if state.page == .notifications {
                InboxStatus(inbox: model.inbox)
                Spacer(minLength: 4)
                if !model.isDemo {
                    TransferButton(title: "体验演示", icon: "play.circle", tint: Ink.mint) { model.isDemo = true }
                }
            } else if let notice = model.notice {
                Text(notice).foregroundStyle(.white)
            } else if let error = model.listenerError {
                Text(error).foregroundStyle(Ink.amber).help(error)
            } else {
                switch state.page {
                case .usage:
                    if model.usageAgents.isEmpty {
                        Label("工具按需连接，数据仅在本机处理", systemImage: "lock")
                    } else {
                        Label("圆环表示剩余额度", systemImage: "circle.dashed")
                    }
                case .sessions:
                    Label("审批与回复在原工具中完成", systemImage: "arrow.up.forward.app")
                case .system:
                    SystemHint(section: state.systemSection, demo: model.isDemo, enabled: model.sources.monitor)
                case .devices:
                    Label(model.isDemo ? "模拟电量 · 未读取本机蓝牙设备" : "蓝牙设备仅在点按读取时查询，离开设备页后清除",
                          systemImage: "lock")
                case .settings:
                    Label(model.isDemo ? "演示隔离中 · 退出后需手动重启剪贴板记录" : "演示会暂停剪贴板记录，断开音乐、日历并清除天气",
                          systemImage: "hand.raised")
                        .minimumScaleFactor(0.85)
                case .music, .transfer, .planner, .weather, .notifications: EmptyView()
                }
            }
            if ![DeckPage.music, .transfer, .planner, .weather, .notifications].contains(state.page) { Spacer(minLength: 2) }
            if !model.isDemo && state.page == .usage {
                usageControls
            } else if state.page == .settings {
                Button { state.onPreferences() } label: {
                    Label("外观与快捷键", systemImage: "menubar.rectangle")
                        .padding(.horizontal, 6).frame(height: 24)
                }.buttonStyle(DeckButtonStyle())
            } else if state.page == .system && (model.sources.monitor || model.isDemo) {
                SystemSampleCount(history: model.systemHistory)
            } else if state.page == .sessions {
                Text(model.isDemo ? "演示中无法跳转" : "共 \(model.sessions.count) 个会话")
            } else if state.page == .usage {
                Button { state.page = .sessions } label: {
                    HStack(spacing: 6) {
                        Circle().fill(model.waiting > 0 ? Ink.amber : Ink.mint).frame(width: 5, height: 5)
                        Text("\(model.running) 运行中 · \(model.waiting) 待处理")
                    }
                }.buttonStyle(DeckButtonStyle())
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .lineLimit(1)
        .foregroundStyle(Ink.muted)
        .padding(.horizontal, 4)
    }

    @ViewBuilder private var usageControls: some View {
        let agents = model.usageAgents
        let page = AgentPages(agents, index: state.usagePage)
        if agents.isEmpty {
            Button { model.isDemo = true } label: {
                Label("体验演示", systemImage: "play.circle")
                    .padding(.horizontal, 7).frame(height: 24)
            }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
        } else {
            let codex = page.items.contains(.builtin(.codex))
            let files = page.items.compactMap { agent -> UUID? in
                guard case .custom(let item) = agent, item.fileURL != nil else { return nil }
                return item.id
            }
            if page.count > 1 {
                AgentPager(page: page) { state.selectUsagePage($0, count: page.count) }.fixedSize()
            }
            Button {
                SettingsRoute.sources.open(state)
                let management = AgentPages(agents, index: page.index * 2 / 3, size: 3)
                state.selectUsageSettingsPage(management.index, count: management.count)
            } label: {
                Label("管理智能体", systemImage: "slider.horizontal.3")
                    .padding(.horizontal, 8).frame(height: 26)
            }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: !codex && files.isEmpty)).fixedSize()
            if codex || !files.isEmpty {
                let busy = (codex && model.refreshing) || files.contains { model.customSnapshots[$0]?.isRefreshing == true }
                Button { model.refresh(codex: codex, files: !files.isEmpty) } label: {
                    Label(busy ? "正在刷新" : "刷新用量", systemImage: "arrow.clockwise")
                        .padding(.horizontal, 9).frame(height: 26)
                }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true)).fixedSize()
                .disabled(busy)
            }
        }
    }
}

private struct NotificationTab: View {
    @ObservedObject var inbox: InboxModel
    @ObservedObject var state: DeckState
    var body: some View { PageTab(page: .notifications, state: state, count: inbox.unreadCount) }
}

private struct PageTab: View {
    let page: DeckPage
    @ObservedObject var state: DeckState
    let count: Int

    var body: some View {
        let selected = state.page == page
        let hover = state.hoveredPage == page
        let hint = count == 0 ? "" : page == .notifications ? "，\(count) 条未读" : "，\(count) 项待处理"
        Button { state.page = page } label: {
            Image(systemName: page.icon)
                .font(.system(size: 16.5, weight: selected ? .semibold : .medium))
                .frame(width: 39, height: 34)
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Circle().fill(Ink.amber).frame(width: 5, height: 5)
                            .padding(.trailing, 4).padding(.top, 4)
                    }
                }
                .background(Color.white.opacity(hover && !selected ? 0.035 : 0), in: RoundedRectangle(cornerRadius: 8))
                .frame(width: 45, height: 36)
        }
        .buttonStyle(NavigationStyle(selected: selected, hover: hover))
        .background {
            if state.sheetHost != nil { NavigationHoverArea(state: state, page: page) }
        }
        .overlay(alignment: .bottom) {
            if hover {
                HStack(spacing: 6) {
                    Text(page.label).foregroundStyle(.white)
                    Text("⌘" + page.shortcutDigit).foregroundStyle(Ink.muted).monospacedDigit()
                }
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 9).frame(height: 25).fixedSize()
                .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))
                .shadow(color: .black.opacity(0.5), radius: 5, y: 2)
                .offset(y: 27).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(page.label + hint)
        .keyboardShortcut(page.shortcut, modifiers: .command)
    }
}

private struct NavigationStyle: ButtonStyle {
    let selected: Bool
    let hover: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let tint = selected ? Ink.mint : Color.white
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .foregroundStyle(selected || hover ? tint : Ink.muted)
            .background {
                shape.fill(tint.opacity(selected ? (hover ? 0.21 : 0.135) : hover ? 0.065 : 0))
                    .overlay(shape.strokeBorder(tint.opacity(contrast == .increased ? 0.6 : selected ? 0.15 : 0), lineWidth: 0.75))
                    .frame(width: 39, height: 34)
            }
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

struct CompactView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject private var inbox: InboxModel
    let gap: CGFloat

    init(model: DashboardModel, gap: CGFloat) {
        self.model = model
        self.inbox = model.inbox
        self.gap = gap
    }

    static func timerDue(_ items: [InboxItem]) -> Bool {
        items.contains { !$0.isRead && !$0.isSession && $0.planDate == nil }
    }

    var body: some View {
        HStack(spacing: 0) {
            let agents = model.usageAgents
            HStack(spacing: agents.count > 2 ? 4 : 7) {
                if agents.isEmpty {
                    Image(systemName: "rectangle.topthird.inset.filled").foregroundStyle(Ink.mint)
                        .font(.system(size: 16, weight: .semibold)).accessibilityLabel("尚未添加智能体")
                } else {
                    ForEach(agents.prefix(2)) { agent in ring(agent) }
                    if agents.count == 1, let value = model.remaining(agents[0]) {
                        Text(UsageAgent.percent(value)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.76)
                            .accessibilityHidden(true)
                    } else if agents.count > 2 {
                        Text("+\(agents.count - 2)").font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Ink.muted).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }.frame(width: 78)
            Color.black.frame(width: gap)
            HStack(spacing: 4) {
                if model.isDemo {
                    Text("演示").font(.system(size: 9, weight: .semibold)).foregroundStyle(Ink.amber)
                    Image(systemName: "bell.fill").foregroundStyle(Ink.amber)
                    Text("\(model.waiting)").monospacedDigit()
                        .accessibilityLabel("\(model.waiting) 项待处理")
                } else if model.waiting > 0 {
                    Image(systemName: "bell.fill").foregroundStyle(Ink.amber)
                    Text("\(model.waiting) 待处理")
                } else if Self.timerDue(inbox.items) {
                    Image(systemName: "alarm.fill").foregroundStyle(Ink.amber).accessibilityHidden(true)
                    Text("时间到").fontWeight(.semibold).accessibilityLabel("计时提醒已到，请查看通知")
                } else if let alert = inbox.items.first(where: { !$0.isRead && $0.planDate != nil }) {
                    CompactPlan(planner: model.planner, alert: alert)
                } else if model.low {
                    Label("额度低", systemImage: "exclamationmark.circle").foregroundStyle(Ink.amber)
                } else if let notice = model.notice, notice.count < 6 {
                    Text(notice)
                } else if model.running > 0 {
                    Image(systemName: "waveform").foregroundStyle(Ink.mint)
                    Text("\(model.running) 运行")
                } else {
                    CompactPlan(planner: model.planner)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.77)
            .frame(width: 68).padding(.trailing, 10)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 156 + gap, height: 32)
        .background(Color.black)
    }

    private func ring(_ agent: UsageAgent) -> some View {
        let value = model.remaining(agent)
        let tint: Color
        switch agent {
        case .builtin(let p): tint = p.accent
        case .custom: tint = Ink.purple
        }
        return ZStack {
            Circle().stroke(Color.white.opacity(0.24), style: StrokeStyle(lineWidth: 2.4, dash: value == nil ? [2, 2] : []))
            if let value, value > 0 {
                Circle().trim(from: 0, to: value / 100)
                    .stroke(value <= 10 ? Ink.red : tint,
                            style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Group {
                switch agent {
                case .builtin(let provider): Image(systemName: provider.symbol)
                case .custom: Text(String(agent.name.prefix(1)).uppercased()).lineLimit(1)
                }
            }.font(.system(size: 8, weight: .bold))
                .foregroundStyle(value == nil ? Ink.muted : tint)
        }
        .frame(width: 20, height: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(agent.name + (value.map { " 剩余 " + UsageAgent.percent($0) } ?? " 暂无额度"))
    }
}

private struct CompactPlan: View {
    @ObservedObject var planner: PlannerModel
    var alert: InboxItem?

    var body: some View {
        if let alert {
            pair("日程提醒", alert.title, tint: Ink.amber)
        } else if let summary = planner.summary, !summary.isEmpty {
            if let split = summary.range(of: " · ") {
                pair(String(summary[..<split.lowerBound]), String(summary[split.upperBound...]), tint: Ink.mint)
            } else {
                Text(verbatim: summary).font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.mint)
            }
        } else {
            Text("MacDeck").font(.system(size: 11.5, weight: .semibold, design: .rounded))
        }
    }

    private func pair(_ label: String, _ title: String, tint: Color) -> some View {
        VStack(spacing: 0) {
            Text(label).font(.system(size: 9.5, weight: .medium)).foregroundStyle(tint).monospacedDigit()
            Text(verbatim: title).font(.system(size: 10.5, weight: .medium)).truncationMode(.tail)
        }.lineLimit(1).frame(width: 65).accessibilityElement(children: .combine)
    }
}
