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
    var shortcut: KeyEquivalent {
        switch self {
        case .usage: "1"
        case .sessions: "2"
        case .system: "3"
        case .settings: "4"
        case .music: "5"
        case .transfer: "6"
        case .today: "7"
        }
    }

    var label: String {
        switch self {
        case .usage: return "用量"
        case .sessions: return "会话"
        case .system: return "系统"
        case .settings: return "设置"
        case .music: return "音乐"
        case .transfer: return "中转"
        case .today: return "今日"
        }
    }
    var icon: String {
        switch self {
        case .usage: return "chart.pie.fill"
        case .sessions: return "terminal"
        case .system: return "waveform.path.ecg"
        case .settings: return "gearshape"
        case .music: return "music.note"
        case .transfer: return "tray.2"
        case .today: return "calendar"
        }
    }
}

struct DashboardView: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var state: DeckState

    var body: some View {
        VStack(spacing: 10) {
            header.frame(height: 38)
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
                case .today:
                    TodayPage(model: model, state: state).id(model.isDemo)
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
            model.watchSystem(state, state.page == .system)
            model.watchMusic(state, mounted: true)
        }
        .onChange(of: state.page) { _, page in
            model.watchDashboard(state, mounted: true)
            model.watchSystem(state, page == .system)
            model.watchMusic(state, mounted: true)
        }
        .onChange(of: state.expanded) { _, _ in
            model.watchDashboard(state, mounted: true)
            model.watchSystem(state, state.page == .system)
            model.watchMusic(state, mounted: true)
        }
        .onChange(of: state.systemSection) { _, _ in
            model.watchSystem(state, state.page == .system)
        }
        .onChange(of: state.settingsSection) { _, _ in
            model.watchDashboard(state, mounted: true)
        }
        .onChange(of: state.todaySection) { _, _ in
            model.watchDashboard(state, mounted: true)
        }
        .onDisappear {
            model.watchDashboard(state, mounted: false)
            model.watchSystem(state, false)
            model.watchMusic(state, mounted: false)
        }
    }

    private var header: some View {
        HStack(spacing: 2) {
            Image(systemName: "rectangle.topthird.inset.filled")
                .foregroundStyle(Ink.mint).font(.system(size: 17, weight: .semibold))
                .padding(.leading, 5).accessibilityLabel("MacDeck").help("MacDeck")
            Spacer(minLength: 3)
            ForEach(DeckPage.allCases, id: \.self) { page in
                if page == .today {
                    TodayTab(inbox: model.inbox, state: state)
                } else {
                    PageTab(page: page, state: state, count: page == .sessions ? model.waiting : 0)
                }
            }
            Spacer(minLength: 3)
            GlyphButton(icon: state.pinned ? "pin.fill" : "pin", title: state.pinned ? "取消固定" : "固定面板",
                        active: state.pinned) { state.pinned.toggle() }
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
            } else if state.page == .today {
                TodayFooter(model: model, section: state.todaySection)
            } else if let notice = model.notice {
                Text(notice).foregroundStyle(.white)
            } else if let error = model.listenerError {
                Text(error).foregroundStyle(Ink.amber).help(error)
            } else {
                switch state.page {
                case .usage:
                    if model.quotas.isEmpty {
                        Label("工具按需连接，数据仅在本机处理", systemImage: "lock")
                    } else {
                        Label("圆环表示剩余额度", systemImage: "circle.dashed")
                    }
                case .sessions:
                    Label("审批与回复在原工具中完成", systemImage: "arrow.up.forward.app")
                case .system:
                    SystemHint(section: state.systemSection, demo: model.isDemo, enabled: model.sources.monitor)
                case .settings:
                    Label(model.isDemo ? "演示隔离中 · 退出后需手动重启剪贴板记录" : "演示会暂停剪贴板记录，断开音乐、日历并清除天气",
                          systemImage: "hand.raised")
                        .minimumScaleFactor(0.85)
                case .music, .transfer, .today: EmptyView()
                }
            }
            if ![DeckPage.music, .transfer, .today].contains(state.page) { Spacer(minLength: 2) }
            if !model.isDemo && state.page == .usage && model.sources.codex {
                Button { model.refresh() } label: {
                    Label(model.refreshing ? "正在刷新" : "刷新 Codex", systemImage: "arrow.clockwise")
                        .padding(.horizontal, 9).frame(height: 26)
                }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
                .disabled(model.refreshing)
            } else if state.page == .settings {
                Button { state.onPreferences() } label: {
                    Label("外观与快捷键", systemImage: "menubar.rectangle")
                        .padding(.horizontal, 6).frame(height: 24)
                }.buttonStyle(DeckButtonStyle())
            } else if !model.isDemo && state.page == .usage && !model.sources.codex {
                Button { model.isDemo = true } label: {
                    Label("体验演示", systemImage: "play.circle")
                        .padding(.horizontal, 7).frame(height: 24)
                }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
            } else if state.page == .system && state.systemSection != .devices && (model.sources.monitor || model.isDemo) {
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
}

private struct TodayTab: View {
    @ObservedObject var inbox: InboxModel
    @ObservedObject var state: DeckState
    var body: some View { PageTab(page: .today, state: state, count: inbox.unreadCount) }
}

private struct PageTab: View {
    let page: DeckPage
    @ObservedObject var state: DeckState
    let count: Int

    var body: some View {
        let selected = state.page == page
        let hint = count == 0 ? "" : page == .today ? "，\(count) 条未读" : "，\(count) 项待处理"
        return Button { state.page = page } label: {
            HStack(spacing: 4) {
                Image(systemName: page.icon).font(.system(size: 12, weight: .medium))
                Text(page.label).font(.system(size: 12.5, weight: selected ? .bold : .medium))
                if count > 0 { Circle().fill(Ink.amber).frame(width: 5, height: 5) }
            }.frame(width: 63, height: 32)
        }
        .buttonStyle(DeckButtonStyle(tint: selected ? Ink.mint : .white, active: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(page.label + hint)
        .help(page.label + hint + "  ⌘" + String(page.shortcut.character))
        .keyboardShortcut(page.shortcut, modifiers: .command)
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
        items.contains { !$0.isRead && !$0.isSession }
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                ForEach(AIProvider.allCases, id: \.self) { p in ring(p) }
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
                    Text("时间到").fontWeight(.semibold).accessibilityLabel("计时提醒已到，请查看今日通知")
                } else if model.low {
                    Label("额度低", systemImage: "exclamationmark.circle").foregroundStyle(Ink.amber)
                } else if let notice = model.notice, notice.count < 6 {
                    Text(notice)
                } else if model.running > 0 {
                    Image(systemName: "waveform").foregroundStyle(Ink.mint)
                    Text("\(model.running) 运行")
                } else {
                    Text("MacDeck").font(.system(size: 11.5, weight: .semibold, design: .rounded))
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

    private func ring(_ p: AIProvider) -> some View {
        let stale = model.stale(p)
        let value = stale ? nil : model.windows(p).first?.remainingPercent
        return ZStack {
            Circle().stroke(Color.white.opacity(0.24), style: StrokeStyle(lineWidth: 2.4, dash: value == nil ? [2, 2] : []))
            if let value {
                Circle().trim(from: 0, to: value / 100)
                    .stroke(value <= 10 ? Ink.red : p.accent,
                            style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: p.symbol).font(.system(size: 8, weight: .bold))
                .foregroundStyle(stale ? Ink.muted : p.accent)
        }
        .frame(width: 20, height: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(p.title + (value.map { " 剩余 \(Int($0.rounded()))%" } ?? (stale ? " 已过期" : " 暂无额度")))
    }
}
