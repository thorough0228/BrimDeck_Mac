import Foundation

@MainActor
enum SettingsChecks {
    private final class Board: TransferPasteboard {
        let changeCount = 1
        let access = BoardAccess.allowed
        func capture() throws -> ClipPayload? { .text("合成文本") }
        func write(_ payload: ClipPayload) -> Bool { false }
        func writeFiles(_ urls: [URL]) -> Bool { false }
    }

    private struct CalendarSource: AgendaSource {
        func authorize() async throws -> Bool { true }
        func read(_ month: DateInterval) async throws -> [AgendaEvent] { [] }
    }

    static func run() -> [String] {
        var failures = [String]()
        let left = DeckState(), right = DeckState()
        let transfer = TransferModel(device: Board(), now: Date.init, frontmostID: { nil }, reveal: { _ in })
        let agenda = AgendaModel(source: { CalendarSource() }, changes: NotificationCenter())
        let model = DashboardModel(agenda: agenda, weather: WeatherModel(), inbox: InboxModel(), transfer: transfer)
        defer { model.stop() }
        if left.settingsSection != .sources || model.sampling || transfer.monitoring || agenda.connected ||
            model.music.source != nil || model.weather.city != nil || model.inbox.systemEnabled {
            failures.append("初始设置或服务状态错误")
        }
        let stored = DataSources(codex: true, claude: false, sessions: true, monitor: false)
        let json = Data(#"{"monitor":false,"sessions":true,"claude":false,"codex":true}"#.utf8)
        if (try? JSONDecoder().decode(DataSources.self, from: json)) != stored { failures.append("旧设置不兼容") }
        model.sources = stored
        right.page = .settings
        right.settingsSection = .features
        left.settingsSection = .about
        SettingsRoute.sources.open(left)
        if left.settingsSection != .sources || left.page != .settings { failures.append("接入设置未返回数据源") }
        if Set(DeckPage.navigationOrder) != Set(DeckPage.allCases) || DeckPage.navigationOrder.count != 10 ||
            Set(DeckPage.navigationOrder.map(\.shortcutDigit)) != Set("0123456789".map(String.init)) ||
            Set(DeckPage.navigationOrder.map(\.icon)).count != 10 || DeckPage.devices.shortcutDigit != "0" {
            failures.append("一级导航的图标、键位或页面重复")
        }
        for page in DeckPage.allCases {
            left.settingsSection = .about
            SettingsRoute.page(page).open(left)
            if left.page != page || (page == .settings && left.settingsSection != .sources) {
                failures.append("关于页跳转失败")
            }
        }
        for section in [SystemSection.details, .overview] {
            SettingsRoute.system(section).open(left)
            if left.page != .system || left.systemSection != section { failures.append("系统跳转失败") }
        }
        for section in [TransferSection.files, .clipboard] {
            SettingsRoute.transfer(section).open(left)
            if left.page != .transfer || left.transferSection != section || right.transferSection != .clipboard {
                failures.append("中转跳转失败或影响另一屏界面")
            }
        }
        for section in [PlannerSection.note, .todos, .events] {
            SettingsRoute.planner(section).open(left)
            if left.page != .planner || left.plannerSection != section { failures.append("计划跳转失败") }
        }
        SettingsRoute.page(.music).open(left)
        if left.page != .music || right.page != .settings || right.settingsSection != .features ||
            right.plannerSection != .events || left.pinned || right.pinned || model.music.source != nil {
            failures.append("功能页跳转串屏、抢焦点或自动连接")
        }
        transfer.start()
        transfer.setMonitoring(true)
        if !model.transfer.monitoring { failures.append("模拟记录未开启") }
        FeatureControls.pause(transfer)
        if model.transfer.monitoring { failures.append("暂停记录未同步") }
        agenda.setVisible(true)
        agenda.connect()
        if !model.agenda.isLoading { failures.append("模拟日历未发起连接") }
        FeatureControls.disconnect(agenda)
        if model.agenda.isLoading || model.agenda.connected || !model.agenda.status.isEmpty {
            failures.append("断开日历未取消进行中的连接")
        }
        model.isDemo = true
        FeatureControls.disconnect(agenda)
        if agenda.events.isEmpty || !transfer.isDemo { failures.append("演示功能隔离失败") }
        model.isDemo = false
        if model.sources != stored || !transfer.clips.isEmpty || transfer.monitoring || !agenda.events.isEmpty {
            failures.append("退出演示后残留模拟内容或修改原有开关")
        }
        return failures + calendarChecks() + usageChecks() + plannerChecks() + compactChecks()
    }

    private static func compactChecks() -> [String] {
        let model = DashboardModel()
        defer { model.stop() }
        var failures: [String] = []
        model.compactChoice = .transfer
        model.sources.customAgents = [CustomUsageAgent(name: "One", remainingPercent: 70),
                                      CustomUsageAgent(name: "Two", remainingPercent: 40),
                                      CustomUsageAgent(name: "Three", remainingPercent: 0)]
        if model.compactRoute(right: false) != .usage(index: 0) ||
            model.compactRoute(right: true) != .usage(index: 1) {
            failures.append("收起左侧或第三项低额度未定位正确用量页")
        }
        model.sources.customAgents.removeLast()
        if model.compactRoute(right: true) != nil { failures.append("文件和消息均为空时未恢复默认标志") }
        model.showCompactPreview(.automatic)
        if model.compactRoute(right: true) != .sessions { failures.append("自动演示未显示待处理会话") }
        for (choice, target) in [(CompactChoice.weather, CompactRoute.weather), (.transfer, .transferFiles),
                                  (.unread, .notifications)] {
            model.compactChoice = choice
            if model.compactRoute(right: true) != target { failures.append("收起选项和定位不一致") }
        }
        model.compactChoice = .planner
        if case .planner(_, .events) = model.compactRoute(right: true) {} else {
            failures.append("演示计划未映射到日程")
        }
        if CompactSummary.weather(model.weather.report, stale: true) != nil {
            failures.append("收起状态仍展示过期天气")
        }
        model.isDemo = false
        if model.compactChoice != .transfer || model.compactRoute(right: true) != nil {
            failures.append("演示修改了真实收起偏好或残留样本")
        }
        let next = Date(timeIntervalSince1970: 1_800_000_000)
        let note = CompactSummary.plan("敏感便签正文", target: .init(day: next, kind: .note))
        let todo = CompactSummary.plan("待办 · 带回资料", target: .init(day: next, kind: .todos))
        if note?.title != "今日便签" || note?.route != .planner(date: next, section: .note) ||
            todo?.route != .planner(date: next, section: .todos) {
            failures.append("便签隐私或计划子页映射异常")
        }
        return failures
    }

    private static func plannerChecks() -> [String] {
        let calendar = AgendaDisplay.calendar
        let first = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let second = calendar.date(byAdding: .day, value: 1, to: first)!
        let model = DashboardModel()
        defer { model.stop() }
        let planner = model.planner, drafts = model.drafts
        let left = UUID(), right = UUID()
        var failures = [String]()

        // An inert model cannot save to disk. An error must preserve the draft
        // without making it available to the demo editor.
        drafts.begin(first, owner: left)
        drafts.stage("未提交的草稿", on: first, owner: left, planner: planner)
        drafts.finish(first, owner: left, planner: planner)
        if drafts.failure(first) == nil || drafts.text(first, planner: planner) != "未提交的草稿" {
            failures.append("保存失败后丢失便签草稿")
        }
        model.isDemo = true
        if drafts.hasChanges(first) || drafts.text(first, planner: planner) == "未提交的草稿" {
            failures.append("演示暴露真实草稿")
        }
        drafts.begin(first, owner: left)
        drafts.stage("日程\n初稿", on: first, owner: left, planner: planner)
        drafts.begin(first, owner: right)
        drafts.stage("", on: first, owner: left, planner: planner)
        drafts.finish(first, owner: left, planner: planner)
        if drafts.text(first, planner: planner) != "日程\n初稿" || !drafts.editing(first, owner: right) {
            failures.append("另一屏旧编辑框清空便签或抢回焦点")
        }
        drafts.stage("日程\n新稿", on: first, owner: right, planner: planner)
        drafts.begin(second, owner: left)
        drafts.stage("明天的便签", on: second, owner: left, planner: planner)
        drafts.finish(first, owner: right, planner: planner)
        if planner.note(on: first) != "日程\n新稿" || !drafts.hasChanges(second) {
            failures.append("快速切日后便签串写")
        }
        drafts.flush(planner)
        if planner.note(on: second) != "明天的便签" || drafts.hasChanges(second) {
            failures.append("收起或失焦时未提交便签")
        }
        drafts.begin(second, owner: right)
        drafts.stage("演示中途退出", on: second, owner: right, planner: planner)
        model.isDemo = false
        drafts.finish(second, owner: right, planner: planner)
        if drafts.text(first, planner: planner) != "未提交的草稿" || drafts.hasChanges(second)
            || !planner.note(on: second).isEmpty || !planner.events.isEmpty || !planner.todos.isEmpty {
            failures.append("演示切换后便签或计划混入真实数据")
        }

        let event = PlanEvent(title: "演示", start: first, end: first.addingTimeInterval(1800), reminderMinutes: 5)
        let item = PlanOccurrence(event: event, start: event.start, end: event.end)
        let row = PlannerRow.rows([item], []).first
        if row?.detail(at: first) != "进行中 · 还剩 30 分钟" ||
            row?.detail(at: first.addingTimeInterval(-60)) != "提前 5 分钟提醒" ||
            row?.detail(at: second) != "已结束" {
            failures.append("日程开始、结束或提醒状态错误")
        }
        return failures
    }

    private static func usageChecks() -> [String] {
        var failures: [String] = []
        let model = DashboardModel()
        defer { model.stop() }
        model.showUsagePreview(.empty)
        if !model.usageAgents.isEmpty || model.low || !AgentPages([], index: 4).items.isEmpty {
            failures.append("未配置时出现智能体占位或提醒")
        }
        model.showUsagePreview(.codex)
        if model.usageAgents != [.builtin(.codex)] || model.remaining(.builtin(.codex)) != 78 ||
            model.windows(.codex).first?.title != "7 天" || TokenWeek(model.quotas[.codex], now: model.now).missing != 0 {
            failures.append("单个 Codex 额度或七日趋势缺失")
        }
        model.showUsagePreview(.claude)
        if model.usageAgents != [.builtin(.claude)] || model.remaining(.builtin(.claude)) != 64 {
            failures.append("仅接入 Claude Code 时显示错误")
        }
        model.showUsagePreview(.json)
        guard case .custom(let file)? = model.usageAgents.first else { return ["自定义文件样本缺失"] }
        if model.usageAgents.count != 1 || model.remaining(.custom(file)) != 82 ||
            model.customSnapshots[file.id]?.todayTokens != 48_200 ||
            model.customSnapshots[file.id]?.valid(at: model.now.addingTimeInterval(900)).remainingPercent != nil {
            failures.append("离线文件样本值或时效错误")
        }
        model.showUsagePreview(.empty)
        let legacy = Data(#"{"codex":true,"sessions":true,"monitor":false,"customAgents":[{},null]}"#.utf8)
        guard let migrated = try? JSONDecoder().decode(DataSources.self, from: legacy) else { return ["无法恢复旧设置"] }
        model.sources = migrated
        if model.usageAgents != [.builtin(.codex)] || !model.quotas.isEmpty ||
            !model.sources.sessions || model.sources.monitor || model.low {
            failures.append("旧来源开关或未收到读数时的显示错误")
        }
        let original = CustomUsageAgent(name: "North", remainingPercent: 0)
        if model.saveCustom(original, replacing: nil) != nil || model.remaining(.custom(original)) != 0 ||
            !model.low || AgentPages(model.usageAgents, index: 50).items.count != 2 {
            failures.append("手动零值、低额度或双卡异常")
        }
        var edited = original
        edited.remainingPercent = AgentEditor.parsePercent(" 12,5％ ")
        if edited.remainingPercent != 12.5 || model.saveCustom(edited, replacing: original) != nil || model.low ||
            model.saveCustom(original, replacing: original) == nil ||
            model.saveCustom(.init(name: "north", remainingPercent: 55), replacing: nil) == nil ||
            AgentEditor.parsePercent("0%") != 0 || AgentEditor.parsePercent("abc") != nil ||
            UsageAgent.percent(0) != "0%" || UsageAgent.percent(0.4) != "0.4%" ||
            UsageAgent.percent(12.5) != "12.5%" || UsageAgent.percent(0.001) == "0%" {
            failures.append("自定义编辑、重名、冲突或小数百分比异常")
        }
        if model.saveCustom(file, replacing: nil) != nil || model.usageAgents.count != 3 ||
            AgentPages(model.usageAgents, index: 1).items != [.custom(file)] {
            failures.append("第三个智能体无法单独访问")
        }
        let saved = model.sources
        if let data = try? JSONEncoder().encode(saved),
           let decoded = try? JSONDecoder().decode(DataSources.self, from: data), decoded == saved {
            model.sources = decoded
        } else { failures.append("智能体列表、身份或原有开关未完整保存") }
        model.isDemo = true
        model.removeAgent(.builtin(.codex))
        model.addBuiltin(.claude)
        model.removeAgent(.custom(edited))
        if model.saveCustom(original, replacing: edited) == nil || model.sources != saved ||
            !model.customSnapshots.isEmpty || model.usageAgents != [.builtin(.codex), .builtin(.claude)] {
            failures.append("演示修改了真实配置或混入自定义读数")
        }
        model.isDemo = false
        if model.usageAgents != saved.agents || !model.quotas.isEmpty || model.remaining(.custom(edited)) != 12.5 {
            failures.append("退出演示后未恢复原智能体")
        }
        model.removeAgent(.custom(file))
        model.removeAgent(.builtin(.codex))
        let final = AgentPages(model.usageAgents, index: 1)
        if final.index != 0 || final.items != [.custom(edited)] || !model.sources.sessions || model.sources.monitor {
            failures.append("移除智能体后页码、卡片或开关异常")
        }
        return failures
    }

    private static func calendarChecks() -> [String] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let day = cal.date(from: DateComponents(year: 2024, month: 3, day: 10))!
        let grid = AgendaDisplay.month(day, calendar: cal)
        let events = [(1, 6), (12, 13), (13, 13), (13, 16), (18, 17), (30, 41)].enumerated().map { i, range in
            AgendaEvent(id: String(i), title: "", start: grid[range.0], end: grid[range.1], allDay: i.isMultiple(of: 2))
        }
        let index = AgendaDisplay.index(events, days: grid, selection: day, calendar: cal)
        let marks = grid.map { date in
            let interval = cal.dateInterval(of: .day, for: date)!
            return events.contains { $0.overlaps(interval) }
        }
        let selected = events.filter { $0.overlaps(cal.dateInterval(of: .day, for: day)!) }
        return marks == index.marks && index.selected == selected ? [] : ["跨月、夏令时或午夜事件索引错误"]
    }
}
