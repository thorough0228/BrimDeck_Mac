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
        for page in DeckPage.allCases {
            left.settingsSection = .about
            SettingsRoute.page(page).open(left)
            if left.page != page || (page == .settings && left.settingsSection != .sources) {
                failures.append("关于页跳转失败")
            }
        }
        for section in [SystemSection.devices, .overview] {
            SettingsRoute.system(section).open(left)
            if left.page != .system || left.systemSection != section { failures.append("系统跳转失败") }
        }
        for section in [TransferSection.files, .clipboard] {
            SettingsRoute.transfer(section, transfer).open(left)
            if left.page != .transfer || model.transfer.section != section { failures.append("中转跳转失败") }
        }
        for section in [TodaySection.notifications, .weather, .calendar] {
            SettingsRoute.today(section).open(left)
            if left.page != .today || left.todaySection != section { failures.append("今日跳转失败") }
        }
        SettingsRoute.page(.music).open(left)
        if left.page != .music || right.page != .settings || right.settingsSection != .features ||
            right.todaySection != .calendar || left.pinned || right.pinned || model.music.source != nil {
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
        return failures + calendarChecks()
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
