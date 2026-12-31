import AppKit
import Combine
import SwiftUI

extension AISessionState {
    var title: String {
        switch self {
        case .running: return "运行中"
        case .waiting: return "待处理"
        case .finished: return "已完成"
        case .failed: return "执行异常"
        case .unknown: return "状态未知"
        }
    }
    var priority: Int {
        switch self {
        case .waiting: return 0
        case .running: return 1
        case .failed: return 2
        case .finished: return 3
        case .unknown: return 4
        }
    }
}

@MainActor
final class DashboardModel: ObservableObject {
    // Only the music subtree subscribes to transport and level updates.
    let music: MediaModel
    let musicAppearance: MusicAppearance
    let transfer: TransferModel
    private let transferSessions = NSMapTable<DeckState, TransferSession>.weakToStrongObjects()

    func transferSession(for state: DeckState) -> TransferSession {
        if let existing = transferSessions.object(forKey: state) { return existing }
        let session = TransferSession(state: state, transfer: transfer)
        transferSessions.setObject(session, forKey: state)
        return session
    }
    let power = DevicePowerModel()
    let agenda: AgendaModel
    let planner = PlannerModel()
    let drafts = PlanDrafts()
    let weather: WeatherModel
    let inbox: InboxModel
    private let dashboardPanels = NSHashTable<DeckState>.weakObjects()
    private var companionPages = Set<DeckPage>()
    private let systemPanels = NSHashTable<DeckState>.weakObjects()
    private var powerVisible = false
    private var batteryTask: Task<Void, Never>?
    private let musicPanels = NSHashTable<DeckState>.weakObjects()
    private var musicVisible = false
    private static let compactKey = "macdeck.compact.right.v1"
    private var realChoice: CompactChoice = .automatic
    @Published var compactChoice: CompactChoice = .automatic {
        didSet {
            guard !isDemo, compactChoice != realChoice else { return }
            realChoice = compactChoice
            if started { UserDefaults.standard.set(compactChoice.rawValue, forKey: Self.compactKey) }
        }
    }

    @Published var sources = DataSources() {
        didSet {
            guard started, !isDemo, oldValue != sources else { return }
            if let data = try? JSONEncoder().encode(sources) {
                UserDefaults.standard.set(data, forKey: Self.sourceKey)
            }
            if sources.customAgents != oldValue.customAgents {
                customStore.configure(sources.customAgents)
            }
            if sources.codex != oldValue.codex || sources.claude != oldValue.claude ||
                sources.sessions != oldValue.sessions || sources.monitor != oldValue.monitor {
                configure()
            }
        }
    }
    @Published var isDemo = false {
        willSet {
            if newValue != isDemo { drafts.switchMode(planner) }
        }
        didSet {
            guard isDemo != oldValue else { return }
            compactChoice = isDemo ? .automatic : realChoice
            transfer.setDemo(isDemo)
            musicAppearance.configure(demo: isDemo, store: started && !isDemo ? .standard : nil)
            music.setDemo(isDemo)
            power.setVisible(false)
            powerVisible = false
            power.setDemo(isDemo)
            configureCompanions()
            configure()
            updateMusicVisibility(force: true)
        }
    }
    @Published private(set) var quotas: [AIProvider: AIQuota] = [:]
    @Published private(set) var customSnapshots: [UUID: CustomUsageSnapshot] = [:]
    private let customStore = CustomUsageStore()
    private var customSubscription: AnyCancellable?
    private(set) var isUsagePreview = false
    @Published private(set) var sessions: [AISession] = []
    @Published private(set) var lastSessionEventAt: [AIProvider: Date] = [:]
    @Published private(set) var refreshing = false
    @Published private(set) var listenerError: String?
    let systemHistory = SystemHistory()
    private(set) var history: [MachineSample] {
        get { systemHistory.samples }
        set { systemHistory.samples = newValue }
    }
    @Published private(set) var sampling = false
    @Published private(set) var now = Date()
    @Published private(set) var notice: String?

    private var started = false
    private var visible = false
    private var hub: IntegrationHub?
    private var monitorTask: Task<Void, Never>?
    private var samplingEpoch: UInt64 = 0
    private typealias Sampler = (MonitorDemand) async -> MachineSample
    private var samplingDemand: MonitorDemand = []
    private var lastSampleDemand: MonitorDemand = []
    private var sampler: Sampler?
    private var makeSampler: () -> Sampler = {
        let monitor = SystemMonitor()
        return { await monitor.measure(demand: $0) }
    }
    private var clock = DashboardClock()
    private var clockDeadline: Date?
    private var clockTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private static let sourceKey = "macdeck.sources.v1"

    var waiting: Int { sessions.filter(SessionFilter.waiting.includes).count }
    var running: Int { sessions.filter(SessionFilter.running.includes).count }

    // Construction is deliberately inert for previews and command line checks.
    convenience init() {
        self.init(agenda: AgendaModel(), weather: WeatherModel(), inbox: InboxModel())
    }

    init(agenda: AgendaModel, weather: WeatherModel, inbox: InboxModel, transfer: TransferModel? = nil,
         music: MediaModel? = nil) {
        let media = music ?? MediaModel()
        self.music = media
        musicAppearance = MusicAppearance(music: media)
        self.transfer = transfer ?? TransferModel()
        self.agenda = agenda
        self.weather = weather
        self.inbox = inbox
    }

    func start() {
        guard !started, !isUsagePreview else { return }
        if !isDemo {
            compactChoice = UserDefaults.standard.string(forKey: Self.compactKey)
                .flatMap(CompactChoice.init(rawValue:)) ?? .automatic
        }
        if !isDemo, let data = UserDefaults.standard.data(forKey: Self.sourceKey),
           let stored = try? JSONDecoder().decode(DataSources.self, from: data) { sources = stored }
        started = true
        customSubscription = customStore.$snapshots.sink { [weak self] snapshots in
            guard let self, self.started, !self.isDemo, self.customSnapshots != snapshots else { return }
            self.customSnapshots = snapshots
            self.updateClock(dataChanged: true)
        }
        transfer.setDemo(isDemo)
        transfer.start()
        musicAppearance.configure(demo: isDemo, store: isDemo ? nil : .standard)
        music.setDemo(isDemo)
        power.setDemo(isDemo)
        configureCompanions()
        planner.start(inbox: inbox, demo: isDemo)
        updateMusicVisibility(force: true)
        configure()
    }

    private func updateClock(at date: Date = Date(), dataChanged: Bool = false) {
        let active = started && visible ? dashboardPanels.allObjects.filter { $0.expanded } : []
        let mode = DashboardClock(usage: active.contains { $0.page == .usage },
                                  sources: active.contains { $0.page == .settings && $0.settingsSection == .sources })
        let entering = (mode.usage && !clock.usage) || (mode.sources && !clock.sources)
        let due = clockDeadline.map { $0 <= date } ?? false
        if started && (due || dataChanged || (entering && (!quotas.isEmpty || !lastSessionEventAt.isEmpty))) {
            now = date
        }
        clock = mode
        let next = started ? mode.deadline(after: date, quotas: quotas, events: lastSessionEventAt) : nil
        guard next != clockDeadline else { return }
        clockTask?.cancel()
        clockTask = nil
        clockDeadline = next
        guard let next else { return }
        clockTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0.01, next.timeIntervalSinceNow))) }
            catch { return }
            guard !Task.isCancelled, let self, self.clockDeadline == next else { return }
            self.clockDeadline = nil
            self.updateClock(dataChanged: true)
        }
    }

    func stop() {
        started = false
        transferSessions.objectEnumerator()?.allObjects.compactMap { $0 as? TransferSession }.forEach { $0.reset() }
        transferSessions.removeAllObjects()
        customSubscription = nil
        customStore.stop()
        if !customSnapshots.isEmpty { customSnapshots.removeAll() }
        updateCompanions()
        agenda.stop()
        weather.stop()
        drafts.flush(planner)
        planner.stop()
        inbox.stop()
        updateSampling()
        power.stop()
        updateMusicVisibility()
        transfer.stop()
        music.stop()
        musicAppearance.configure(demo: false, store: nil)
        updateClock()
        noticeTask?.cancel()
        hub?.onChange = nil
        hub?.configure(codex: false, claude: false, sessions: false)
        hub = nil
    }

    func setVisible(_ active: Bool) {
        visible = active
        updateClock()
        updateCompanions()
        updateMusicVisibility()
        updateSampling()
    }

    func watchDashboard(_ state: DeckState, mounted: Bool) {
        if mounted { dashboardPanels.add(state) }
        else {
            dashboardPanels.remove(state)
            transferSessions.object(forKey: state)?.reset()
            transferSessions.removeObject(forKey: state)
        }
        agenda.setVisibleMonth(mounted && state.expanded && state.page == .planner ? state.plannerDate : nil,
                               for: ObjectIdentifier(state))
        updateClock()
        updateCompanions()
    }

    private func configureCompanions() {
        agenda.setDemo(isDemo)
        weather.setDemo(isDemo)
        inbox.setDemo(isDemo)
        planner.setDemo(isDemo)
        updateCompanions(force: true)
    }

    private func updateCompanions(force: Bool = false) {
        let sections: Set<DeckPage> = started && visible ? Set(dashboardPanels.allObjects.compactMap {
            $0.expanded && [.planner, .weather, .notifications].contains($0.page) ? $0.page : nil
        }) : []
        let changed = sections.symmetricDifference(companionPages)
        companionPages = sections
        if force || changed.contains(.planner) { agenda.setVisible(sections.contains(.planner)) }
        if force || changed.contains(.weather) { weather.setVisible(sections.contains(.weather)) }
        if force || changed.contains(.notifications) { inbox.setVisible(sections.contains(.notifications)) }
    }

    func watchMusic(_ state: DeckState, mounted: Bool) {
        if mounted { musicPanels.add(state) }
        else { musicPanels.remove(state) }
        updateMusicVisibility()
    }

    private var hasMusicPanel: Bool {
        musicPanels.allObjects.contains { $0.expanded && $0.page == .music }
    }

    private func updateMusicVisibility(force: Bool = false) {
        let needed = started && visible && hasMusicPanel
        guard force || musicVisible != needed else { return }
        musicVisible = needed
        music.setVisible(needed)
    }

    func watchSystem(_ state: DeckState, _ active: Bool) {
        if active { systemPanels.add(state) }
        else { systemPanels.remove(state) }
        updateSampling()
    }

    private var currentDemand: MonitorDemand {
        guard started, visible, !isDemo, sources.monitor else { return [] }
        var demand: MonitorDemand = []
        var devices = false
        for panel in systemPanels.allObjects where panel.expanded {
            if panel.page == .system {
                demand.insert(panel.systemSection == .overview ? .overview : .details)
            } else if panel.page == .devices { devices = true }
        }
        // Overview already includes the battery. A standalone devices page
        // keeps its slower battery-only cadence, even when monitoring is off.
        if devices && demand == .details { demand.insert(.battery) }
        return demand
    }

    private func updateSampling() {
        let devices = started && visible && systemPanels.allObjects.contains { $0.expanded && $0.page == .devices }
        let demand = currentDemand
        if powerVisible != devices {
            powerVisible = devices
            power.setVisible(devices)
            if devices && lastSampleDemand.contains(.overview), let previous = history.last {
                systemHistory.battery = previous
            }
        }
        let active = !demand.isEmpty
        updateBattery(needed: devices && !isDemo && !active)
        if active != sampling { sampling = active }
        if demand != samplingDemand {
            samplingDemand = demand
            samplingEpoch &+= 1
            monitorTask?.cancel()
            monitorTask = nil
        }
        guard active else {
            sampler = nil
            lastSampleDemand = []
            if !isDemo && !history.isEmpty { history.removeAll() }
            return
        }
        guard monitorTask == nil else { return }
        let epoch = samplingEpoch
        // Keep the same actor (counters, GPU and volume caches) while any
        // monitor page remains open. Wake immediately on a demand change.
        let measure = sampler ?? makeSampler()
        sampler = measure
        monitorTask = Task { [weak self] in
            defer {
                // A panel may disappear before SwiftUI delivers its change callback.
                if let self, self.samplingEpoch == epoch {
                    self.monitorTask = nil
                    self.updateSampling()
                }
            }
            while !Task.isCancelled, self?.shouldSample(epoch) == true {
                let sample = await measure(demand)
                guard !Task.isCancelled, self?.append(sample, epoch: epoch) == true else { return }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    // Reuse the visible system page's sample. A devices-only window does not
    // initiate any CPU, disk, GPU or network monitoring.
    private func updateBattery(needed: Bool) {
        guard needed else {
            batteryTask?.cancel()
            batteryTask = nil
            if (!powerVisible || isDemo) && systemHistory.battery != nil { systemHistory.battery = nil }
            return
        }
        guard batteryTask == nil else { return }
        if lastSampleDemand.contains(.overview) || lastSampleDemand.contains(.battery),
           let previous = history.last { systemHistory.battery = previous }
        batteryTask = Task { [weak self] in
            while !Task.isCancelled, self?.powerVisible == true {
                let sample = await Self.batteryReading()
                guard !Task.isCancelled, self?.powerVisible == true, self?.isDemo == false else { return }
                self?.systemHistory.battery = sample
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
    }

    private nonisolated static func batteryReading() async -> MachineSample {
        var sample = MachineSample()
        sample.readBattery()
        sample.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        return sample
    }

    private func shouldSample(_ epoch: UInt64) -> Bool {
        epoch == samplingEpoch && !samplingDemand.isEmpty && currentDemand == samplingDemand
    }

    private func append(_ sample: MachineSample, epoch: UInt64) -> Bool {
        guard shouldSample(epoch) else { return false }
        lastSampleDemand = samplingDemand
        if powerVisible { systemHistory.battery = sample }
        var updated = Array(history.suffix(59))
        updated.append(sample)
        history = updated
        return true
    }

    private func configure() {
        noticeTask?.cancel()
        if notice != nil { notice = nil }
        if listenerError != nil && (isDemo || !started) { listenerError = nil }
        defer { updateClock() }
        updateSampling()
        if isDemo {
            customStore.stop()
            if !customSnapshots.isEmpty { customSnapshots.removeAll() }
            hub?.onChange = nil
            hub?.configure(codex: false, claude: false, sessions: false)
            hub = nil
            if refreshing { refreshing = false }
            now = Date()
            loadFixtures()
            return
        }
        if !started || hub == nil {
            if !quotas.isEmpty { quotas.removeAll() }
            if !sessions.isEmpty { sessions.removeAll() }
            if !lastSessionEventAt.isEmpty { lastSessionEventAt.removeAll() }
            if !history.isEmpty { history.removeAll() }
        }
        guard started else { return }
        customStore.configure(sources.customAgents)
        if hub == nil {
            hub = IntegrationHub()
            hub?.onChange = { [weak self] in self?.sync() }
        }
        hub?.configure(codex: sources.codex, claude: sources.claude, sessions: sources.sessions)
        sync()
    }

    private func sync() {
        guard started, !isDemo, let hub else { return }
        if refreshing != hub.isRefreshing { refreshing = hub.isRefreshing }
        if listenerError != hub.listenerError { listenerError = hub.listenerError }
        let events = sources.sessions ? hub.lastSessionEventAt : [:]
        let latest = hub.quotas.filter { sources.enabled($0.key) }
        let timedChange = lastSessionEventAt != events || quotas != latest
        if lastSessionEventAt != events { lastSessionEventAt = events }
        if quotas != latest { quotas = latest }
        updateClock(dataChanged: timedChange)
        let incoming = sources.sessions ? Self.sorted(hub.sessions) : []
        guard sessions != incoming else { return }
        let old = sessions
        sessions = incoming
        receiveChanges(previous: old, current: sessions)
        if let changed = sessions.first(where: { item in
            (item.state == .finished || item.state == .failed) &&
            !old.contains(where: { $0.id == item.id && $0.state == item.state }) &&
            Date().timeIntervalSince(item.updatedAt) < 10
        }) {
            notify(changed.state.title)
        }
    }

    private func receiveChanges(previous: [AISession], current: [AISession]) {
        guard !isDemo else { return }
        let changes = current.filter { item in
            guard [.waiting, .finished, .failed].contains(item.state) else { return false }
            guard let old = previous.first(where: { $0.id == item.id && $0.provider == item.provider }) else { return true }
            return old.state != item.state && old.updatedAt <= item.updatedAt
        }.sorted { $0.updatedAt < $1.updatedAt }
        for item in changes {
            // The opaque session key is used only for in-memory deduplication.
            let key = "\(item.provider.rawValue)-\(item.id)-\(item.state.rawValue)-\(item.updatedAt.timeIntervalSinceReferenceDate)"
            inbox.receive(key: key, title: item.provider.title, detail: item.state.title, at: item.updatedAt)
        }
    }

    private static func sorted(_ values: [AISession]) -> [AISession] {
        values.sorted {
            $0.state.priority == $1.state.priority
                ? $0.updatedAt > $1.updatedAt
                : $0.state.priority < $1.state.priority
        }
    }

    func refresh(codex: Bool = true, files: Bool = true) {
        guard !isDemo, started else { return }
        if codex && sources.codex { hub?.refresh() }
        if files && sources.customAgents.contains(where: { $0.fileURL != nil }) { customStore.refresh() }
    }

    func windows(_ p: AIProvider) -> [AIWindow] {
        guard let quota = quotas[p] else { return [] }
        return quota.windows.filter { ($0.resetsAt ?? .distantFuture) > now }
    }
    func stale(_ p: AIProvider) -> Bool {
        guard let quota = quotas[p] else { return false }
        return now.timeIntervalSince(quota.updatedAt) >= 900
    }
    var low: Bool { lowAgentIndex != nil }

    var lowAgentIndex: Int? {
        usageAgents.firstIndex { agent in
            if case let .builtin(provider) = agent {
                return !stale(provider) && windows(provider).contains { $0.remainingPercent <= 10 }
            }
            return remaining(agent).map { $0 <= 10 } ?? false
        }
    }

    func openTool(_ p: AIProvider) {
        guard started, !isDemo else { return }
        if !IntegrationHub.open(p) { notify("未找到来源应用") }
    }

    func copySetup(_ p: AIProvider, remove: Bool) {
        guard started, !isDemo else { return }
        let command = IntegrationHub.setupCommand(p, remove: remove)
        notify(Self.writeSetup(command, to: .general) ? "已复制，请在终端运行" : "复制失败")
    }

    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    private static func writeSetup(_ command: String, to board: NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        guard item.setString(command, forType: .string), item.setData(Data(), forType: transient) else { return false }
        board.prepareForNewContents(with: .currentHostOnly)
        return board.writeObjects([item])
    }

    private func notify(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.notice = nil
        }
    }

    // Offline-only page arrangements. These snapshots never start a live source.
    func showCompactPreview(_ choice: CompactChoice) {
        guard !started else { return }
        isDemo = true
        compactChoice = choice
    }

    func showUsagePreview(_ preset: UsagePreview) {
        guard !started else { return }
        isUsagePreview = true
        isDemo = false
        sources = DataSources(codex: preset == .codex || preset == .multiple,
                              claude: preset == .claude || preset == .multiple)
        now = Date()
        loadFixtures()
        quotas = quotas.filter { sources.enabled($0.key) }
        customSnapshots.removeAll()
        if preset == .json {
            let item = CustomUsageAgent(name: "Orbit", fileURL: URL(fileURLWithPath: "/synthetic/Orbit.json"))
            sources.customAgents = [item]
            customSnapshots = [item.id: CustomUsageSnapshot(remainingPercent: 82,
                resetsAt: now.addingTimeInterval(18_600), todayTokens: 48_200, weekTokens: 462_000,
                updatedAt: now)]
        }
        if preset == .codex {
            quotas[.codex]?.windows = [.init(title: "7 天", usedPercent: 22,
                                            resetsAt: now.addingTimeInterval(311_400))]
        }
        if preset == .multiple {
            sources.customAgents = [.init(name: "Atlas", remainingPercent: 64)]
        }
        sessions.removeAll()
        lastSessionEventAt.removeAll()
        history.removeAll()
    }

    // Only the offline renderer uses this fixture. Never replace a running hub.
    func showPartialPreview() {
        guard !started else { return }
        isDemo = true
        sessions.removeAll { $0.provider == .claude }
        lastSessionEventAt[.claude] = nil
        quotas = [
            .codex: AIQuota(provider: .codex, windows: [
                .init(title: "5 小时", usedPercent: 94, resetsAt: now.addingTimeInterval(2520))
            ], todayTokens: 0, updatedAt: now, message: "近 7 日有两天未上报",
               dailyTokens: [83_400, nil, 59_200, 94_000, nil, 52_500, 0], issue: .partial),
            .claude: AIQuota(provider: .claude, windows: [
                .init(title: "5 小时", usedPercent: 83, resetsAt: now.addingTimeInterval(-60))
            ], updatedAt: now.addingTimeInterval(-1320), message: "等待状态栏再次上报", issue: .waiting)
        ]
    }

    private func loadFixtures() {
        let base = now
        func at(_ seconds: Double) -> Date { base.addingTimeInterval(seconds) }
        quotas = [
            .codex: AIQuota(provider: .codex, windows: [
                .init(title: "5 小时", usedPercent: 22, resetsAt: at(8_040)),
                .init(title: "7 天", usedPercent: 44, resetsAt: at(311_400))
            ], todayTokens: 128_400, weekTokens: 752_200, updatedAt: base,
               dailyTokens: [83_400, 157_800, 59_200, 94_000, 176_900, 52_500, 128_400]),
            .claude: AIQuota(provider: .claude, windows: [
                .init(title: "5 小时", usedPercent: 36, resetsAt: at(13_320)),
                .init(title: "7 天", usedPercent: 82, resetsAt: at(178_200)),
                .init(title: "消费限额", usedPercent: 56, resetsAt: at(654_000))
            ], updatedAt: base, sessionTokens: 44_100)
        ]
        sessions = [
            .init(id: "c320fad1", provider: .codex, state: .waiting, updatedAt: at(-14)),
            .init(id: "38ab288c", provider: .claude, state: .running, updatedAt: at(-93)),
            .init(id: "882cc73f", provider: .codex, state: .running, updatedAt: at(-231)),
            .init(id: "b69d44e3", provider: .claude, state: .finished, updatedAt: at(-717))
        ]
        lastSessionEventAt = [.codex: at(-14), .claude: at(-93)]
        history = (0..<60).map { MachineSample.fixture($0) }
    }

    static func transferBoardTest() -> [String] {
        var failures: [String] = []
        let board = NSPasteboard.withUniqueName()
        guard board.name != .general else { return ["无法创建独立剪贴板"] }
        defer { board.releaseGlobally() }
        let sampleCommand = "synthetic setup --preview"
        do {
            if !writeSetup(sampleCommand, to: board) || board.pasteboardItems?.count != 1
                || board.pasteboardItems?.first?.types.contains(transient) != true
                || board.string(forType: .string) != sampleCommand {
                failures.append("接入命令的临时标记或文本不完整")
            } else if try TransferBoard(board).capture() != nil {
                failures.append("临时命令被剪贴板历史收录")
            }
        } catch {
            failures.append("独立剪贴板临时命令检查失败")
        }
        return failures
    }

    private static func systemPanelTest() -> [String] {
        var failures: [String] = []
        let model = DashboardModel()
        let left = DeckState(), right = DeckState()
        left.page = .devices
        right.page = .system
        right.expanded = true
        var samplers = 0
        model.makeSampler = {
            samplers += 1
            return { _ in MachineSample.fixture(0) }
        }
        // Exercise visibility transitions synchronously without defaults, hub or device reads.
        model.setVisible(true)
        model.watchSystem(left, true)
        model.watchSystem(right, true)
        if samplers != 0 || model.powerVisible { failures.append("未启动的预览开启了采样") }
        model.started = true
        model.setVisible(true)
        let epoch = model.samplingEpoch
        if samplers != 1 || model.powerVisible || !model.shouldSample(epoch) || model.samplingDemand != .overview {
            failures.append("收起的设备页影响了另一屏的概览")
        }
        left.expanded = true
        model.watchSystem(left, true)
        model.watchSystem(left, true)
        if !model.powerVisible || model.power.isLoading || !model.power.devices.isEmpty ||
            samplers != 1 || model.batteryTask != nil {
            failures.append("系统与设备多屏重复采样、自动读取或提前停止")
        }
        left.expanded = false
        right.systemSection = .details
        model.watchSystem(right, true)
        let detailEpoch = model.samplingEpoch
        if model.powerVisible || model.shouldSample(epoch) || model.samplingDemand != .details ||
            !model.shouldSample(detailEpoch) || left.page != .devices || model.append(.fixture(3), epoch: epoch) {
            failures.append("离开设备页后未清理或子页状态串屏")
        }
        var broadcasts = 0, historyUpdates = 0
        let parent = model.objectWillChange.sink { broadcasts += 1 }
        let child = model.systemHistory.objectWillChange.sink { historyUpdates += 1 }
        for i in 0..<60 { _ = model.append(.fixture(i), epoch: detailEpoch) }
        parent.cancel()
        child.cancel()
        if broadcasts != 0 || historyUpdates != 60 || model.history.count != 60 || !model.sampling {
            failures.append("采样未隔离到系统图表或采样丢失")
        }
        left.expanded = true
        model.watchSystem(left, true)
        if samplers != 1 || model.batteryTask != nil || model.samplingDemand != [.details, .battery] ||
            model.append(.fixture(3), epoch: detailEpoch) || !model.append(.fixture(0), epoch: model.samplingEpoch) {
            failures.append("详情和设备未共享最小采样范围或误接收过期结果")
        }
        let third = DeckState()
        third.page = .system
        third.expanded = true
        model.watchSystem(third, true)
        if model.samplingDemand != [.details, .overview] || samplers != 1 {
            failures.append("多屏查看概览及详情未按需合并")
        }
        third.expanded = false
        model.watchSystem(third, false)
        right.page = .settings
        model.watchSystem(right, false)
        if model.monitorTask != nil || !model.history.isEmpty || model.shouldSample(epoch) {
            failures.append("最后一个系统页离开后仍有采样")
        }
        if !model.powerVisible || model.batteryTask == nil || model.systemHistory.battery?.battery != 86 {
            failures.append("仅保留设备页时丢失电池读数")
        }
        model.setVisible(false)
        if model.batteryTask != nil || model.systemHistory.battery != nil || model.powerVisible {
            failures.append("设备页转入后台后仍在读取或保留电量")
        }
        left.page = .system
        model.setVisible(true)
        model.watchSystem(left, true)
        if samplers != 2 || model.append(.fixture(2), epoch: epoch) || !model.history.isEmpty {
            failures.append("重开后接受旧采样任务")
        }
        model.setVisible(false)
        if model.powerVisible || model.monitorTask != nil { failures.append("隐藏面板后未停止采样") }
        model.started = false
        model.sources.monitor = false
        model.started = true
        model.setVisible(true)
        if model.powerVisible || samplers != 2 { failures.append("监控关闭时请求了系统数据") }
        left.page = .devices
        model.watchSystem(left, true)
        let task = model.batteryTask
        right.page = .devices
        model.watchSystem(right, true)
        left.expanded = false
        model.setVisible(true)
        if task == nil || model.batteryTask != task || !model.powerVisible || model.power.isLoading ||
            model.monitorTask != nil || samplers != 2 {
            failures.append("独立设备电量页依赖监控、重复采样或自动请求外设")
        }
        right.expanded = false
        model.setVisible(true)
        if model.powerVisible || model.batteryTask != nil || task?.isCancelled != true {
            failures.append("最后一个设备窗口关闭后未停止电量刷新")
        }
        model.isDemo = true
        if model.power.devices.isEmpty || !model.power.isDemo || model.history.count != 60 || samplers != 2 {
            failures.append("系统演示未隔离真实采样")
        }
        model.stop()
        model.isDemo = false
        if model.power.isDemo || !model.power.devices.isEmpty || !model.history.isEmpty {
            failures.append("设备演示数据残留")
        }
        var sample = MachineSample(battery: 0, onAC: true, fullyCharged: false, batteryMinutes: 0)
        if SystemReading.supply(sample) != "已接电" { failures.append("充电未知时不应推断未充电") }
        sample.fullyCharged = true
        if SystemReading.supply(sample) != "已接电 · 已充满" { failures.append("已接电且已充满时状态错误") }
        sample.fullyCharged = false
        sample.chargingKnown = true
        if SystemReading.battery(sample) != 0 || SystemReading.supply(sample) != "已接电 · 未充电"
            || SystemReading.estimate(sample) != "暂无时间估算"
            || SystemReading.percent(0) != 0 || SystemReading.percent(.nan) != nil
            || SystemReading.percent(101) != nil || SystemReading.capacity(nil) == SystemReading.capacity(0)
            || SystemReading.uptime(.infinity) != "—" {
            failures.append("接电状态或缺失值处理错误")
        }
        sample.charging = true
        sample.batteryMinutes = 35
        if SystemReading.supply(sample) != "充电中" || !SystemReading.estimate(sample).contains("充满") {
            failures.append("充电预估方向错误")
        }
        return failures
    }

    private static func companionPanelTest() -> [String] {
        var failures: [String] = []
        var clock = Date(timeIntervalSince1970: 1000)
        let box = InboxModel(now: { clock })
        let model = DashboardModel(agenda: AgendaModel(), weather: WeatherModel(), inbox: box)
        let rows = [AISessionState.running, .waiting, .failed, .finished, .unknown].enumerated().map {
            AISession(id: "synthetic-\($0.offset)", provider: .codex, state: $0.element, updatedAt: clock)
        }
        model.receiveChanges(previous: [], current: rows)
        model.receiveChanges(previous: [], current: rows)
        clock.addTimeInterval(1)
        var updated = rows
        updated[1].updatedAt = clock
        updated[0].state = .waiting
        updated[0].updatedAt = clock
        model.receiveChanges(previous: rows, current: updated)
        if box.unreadCount != 4 || box.items.contains(where: { $0.title != "Codex" || $0.detail.contains("synthetic") })
            || CompactView.timerDue(box.items) {
            failures.append("会话通知去重、筛选或文案异常")
        }
        model.compactChoice = .weather
        if model.compactRoute(right: true) != .notifications || model.weather.isLoading {
            failures.append("无天气缓存时未自动回退或自行请求天气")
        }
        let day = AgendaDisplay.calendar.startOfDay(for: clock)
        let plan = InboxItem(id: "plan-preview", title: "演示日程", detail: "即将开始", date: clock,
                             isRead: false, isSession: false, planDate: day)
        box.syncPlanAlerts([plan], demo: false)
        if model.compactRoute(right: true) != .planner(date: day, section: .events) || box.unreadCount != 5 {
            failures.append("日程提醒定位或仅悬停误标已读")
        }
        box.remind(inMinutes: 1)
        clock.addTimeInterval(61)
        box.setVisible(true)
        if !CompactView.timerDue(box.items) || box.systemEnabled || model.compactRoute(right: true) != .notifications {
            failures.append("计时到点未优先显示或定位通知页")
        }
        model.sessions = rows
        if model.compactRoute(right: true) != .sessions || box.unreadCount != 6 {
            failures.append("待处理会话未优先或悬停修改了通知")
        }
        model.sessions = []
        box.markAllRead()
        if CompactView.timerDue(box.items) { failures.append("已读提醒仍显示在收起面板") }
        let a = DeckState(), b = DeckState()
        a.page = .planner
        b.page = .weather
        a.expanded = true
        model.watchDashboard(a, mounted: true)
        model.watchDashboard(b, mounted: true)
        model.setVisible(true)
        if !model.companionPages.isEmpty { failures.append("未启动时访问日历或天气") }
        model.isDemo = true
        if model.agenda.events.isEmpty || model.weather.report?.days.count != 5 || !box.isDemo {
            failures.append("离线预览缺少计划、天气或通知演示数据")
        }
        model.start()
        if model.companionPages != [.planner] { failures.append("收起的天气页仍请求刷新") }
        b.expanded = true
        model.setVisible(true)
        if model.companionPages != [.planner, .weather] { failures.append("独立页面多屏可见性异常") }
        let original = model.weather.report
        model.weather.search("样本")
        model.weather.cancelSearch()
        if !model.weather.cities.isEmpty || model.weather.report != original { failures.append("换城返回后原天气丢失") }
        a.page = .weather
        model.watchDashboard(a, mounted: true)
        model.watchDashboard(b, mounted: false)
        if model.companionPages != [.weather] { failures.append("提前停止另一屏的天气") }
        a.page = .notifications
        model.watchDashboard(a, mounted: true)
        if model.companionPages != [.notifications] { failures.append("通知页切换失败") }
        model.setVisible(false)
        if !model.companionPages.isEmpty { failures.append("隐藏后仍有活跃页面") }
        model.stop()
        if model.agenda.connected || !model.agenda.events.isEmpty || model.weather.report != nil ||
            !box.items.isEmpty || !box.pending.isEmpty { failures.append("退出时计划、天气或通知未清理") }
        let cal = AgendaDisplay.calendar
        let month = cal.date(from: DateComponents(year: 2026, month: 8, day: 1))!
        let grid = AgendaDisplay.month(month, calendar: cal)
        if grid.count != 42 || cal.component(.weekday, from: grid[0]) != 2 || cal.component(.day, from: grid[35]) != 31
            || WeatherDisplay.percent(0) == WeatherDisplay.percent(nil)
            || WeatherDisplay.temperature(0) == WeatherDisplay.temperature(.nan) {
            failures.append("六周月历或天气零值处理异常")
        }
        return failures
    }

    private static func clockTest() -> [String] {
        var failures: [String] = []
        let model = DashboardModel()
        model.isDemo = true
        model.start()
        let baseline = model.now
        let compact = model.clockDeadline
        if compact != baseline.addingTimeInterval(900) { failures.append("收起演示在前 600 秒存在多余时钟") }
        let left = DeckState(), right = DeckState()
        left.expanded = true
        right.expanded = true
        right.page = .settings
        right.settingsSection = .features
        model.setVisible(true)
        model.watchDashboard(left, mounted: true)
        model.watchDashboard(right, mounted: true)
        let first = model.clockDeadline
        if first == nil || first! > baseline.addingTimeInterval(60) { failures.append("用量页未按分钟更新") }
        var count = 0
        let listener = model.objectWillChange.sink { count += 1 }
        for _ in 0..<20 {
            model.setVisible(true)
            model.watchDashboard(right, mounted: true)
        }
        listener.cancel()
        if count != 0 || model.clockDeadline != first { failures.append("重复可见回调触发整面板更新") }
        left.expanded = false
        model.watchDashboard(left, mounted: true)
        if model.clockDeadline != compact { failures.append("离开用量页仍有分钟刷新") }
        let reset = baseline.addingTimeInterval(42)
        model.quotas = [.codex: AIQuota(provider: .codex, windows: [
            .init(title: "样本", usedPercent: 99, resetsAt: reset)
        ], updatedAt: baseline)]
        model.updateClock(at: baseline, dataChanged: true)
        if !model.low || model.clockDeadline != reset { failures.append("收起时丢失低额度提示或重置时间") }
        model.updateClock(at: reset)
        if model.low || model.clockDeadline != compact { failures.append("过期窗口仍提示低额度") }
        model.updateClock(at: baseline.addingTimeInterval(900))
        if !model.stale(.codex) || model.clockTask != nil { failures.append("过期后仍有无效刷新") }
        model.stop()
        if model.clockDeadline != nil || model.clockTask != nil { failures.append("退出未释放时钟") }
        return failures
    }

    static func selfTest() -> [String] {
        var failures: [String] = []
        failures += SettingsChecks.run()
        failures += TransferSessionChecks.run()
        failures += InboxChecks.run()
        failures += clockTest()
        failures += systemPanelTest()
        failures += companionPanelTest()
        let model = DashboardModel()
        let left = DeckState(), right = DeckState()
        left.page = .music
        right.page = .music
        model.watchMusic(left, mounted: true)
        if model.hasMusicPanel { failures.append("收起时仍请求音乐刷新") }
        left.expanded = true
        right.expanded = true
        model.watchMusic(right, mounted: true)
        left.page = .usage
        if !model.hasMusicPanel { failures.append("另一屏的音乐页仍可见") }
        model.watchMusic(right, mounted: false)
        if model.hasMusicPanel || model.musicVisible { failures.append("已移除的音乐页仍在请求刷新") }
        if PlaybackIndicator(known: false, playing: true).action != "播放或暂停"
            || PlaybackIndicator(known: false, playing: false).symbol != "playpause.fill"
            || PlaybackIndicator(known: true, playing: true) != .playing
            || PlaybackIndicator(known: true, playing: false) != .paused {
            failures.append("播放状态未知时应显示通用播放或暂停操作")
        }
        if MusicTimeline.clock(-1) != "--:--" || MusicTimeline.progress(-5, width: 110) != 0
            || MusicTimeline.progress(55, width: 110) != 0.5
            || MusicTimeline.progress(155, width: 110) != 1 || MusicTimeline.progress(.nan, width: 0) != 0
            || MusicTimeline.clock(.infinity) != "--:--" || MusicTimeline.clock(3_601.6) != "1:00:01" {
            failures.append("播放时间或拖动边界异常")
        }
        failures += MusicPageChecks.run()
        let bars = LevelBars(history: [.nan, 0, 0.25, 1])
        if bars.scale(at: 35) != nil || bars.scale(at: 36) != nil || bars.scale(at: 37) == nil
            || bars.scale(at: 38) != 0.5 || bars.scale(at: 39) != 1 {
            failures.append("音量历史缺失值、静音或时间方向异常")
        }
        model.isDemo = true
        if model.music.title.isEmpty || !model.music.canToggle || model.music.playbackIndicator != .playing {
            failures.append("音乐离线预览缺少曲目或播放控制")
        }
        if !model.transfer.isDemo || model.transfer.monitoring || model.transfer.clips.isEmpty || model.transfer.files.isEmpty {
            failures.append("未启动的中转演示缺少独立样本")
        }
        // Starting in demo mode skips preferences and never creates a live hub.
        model.start()
        model.setVisible(true)
        left.page = .music
        model.watchMusic(left, mounted: true)
        model.watchMusic(right, mounted: true)
        left.expanded = false
        model.watchMusic(left, mounted: true)
        if !model.musicVisible || model.hub != nil { failures.append("多屏音乐演示隔离异常") }
        model.setVisible(false)
        if model.musicVisible { failures.append("隐藏后音乐刷新仍开启") }
        model.stop()
        if !model.transfer.clips.isEmpty || !model.transfer.files.isEmpty || model.transfer.monitoring {
            failures.append("停止后仍有中转记录")
        }
        model.start()
        if !model.transfer.isDemo || model.transfer.monitoring { failures.append("中转演示重启异常") }
        if !model.music.isDemo || model.musicVisible || model.hub != nil { failures.append("音乐演示重启异常") }
        model.stop()
        model.isDemo = false
        model.isDemo = true
        if model.waiting != 1 || model.running != 2 || model.windows(.codex).count != 2 {
            failures.append("演示数据不一致")
        }
        if sorted(Array(model.sessions.reversed())).first?.state != .waiting {
            failures.append("会话排序异常")
        }
        let more = model.sessions + [
            AISession(id: "failed", provider: .claude, state: .failed),
            AISession(id: "unknown", provider: .codex, state: .unknown)
        ]
        if SessionFilter.allCases.map({ more.filter($0.includes).count }) != [6, 1, 2, 2] {
            failures.append("会话筛选错误，未知状态不能算作已结束")
        }
        let week = TokenWeek(model.quotas[.codex], now: model.now)
        if week.missing != 0 || week.today != 128_400 || week.total != week.days.compactMap(\.count).reduce(0, +)
            || model.windows(.claude).count != 3 || model.lastSessionEventAt.count != 2 {
            failures.append("完整趋势、额度窗口或模拟上报时间错误")
        }
        model.now = model.now.addingTimeInterval(8_041)
        if !model.stale(.codex) || model.windows(.codex).count != 1 {
            failures.append("未剔除重置窗口或未标记过期")
        }
        model.isDemo = false
        let original = model.sources
        model.showPartialPreview()
        var sample = model.quotas[.codex]
        sample?.weekTokens = 10
        let partial = TokenWeek(sample, now: model.now)
        let next = TokenWeek(sample, now: model.now.addingTimeInterval(172_800))
        if !model.isDemo || model.hub != nil || model.sources != original || !model.stale(.claude)
            || !model.windows(.claude).isEmpty || partial.missing != 2 || partial.today != 0
            || partial.total != nil || next.missing != 7 || next.today != nil {
            failures.append("缺失日、零值、跨日或预览隔离错误")
        }
        model.isDemo = false
        if !model.quotas.isEmpty || !model.sessions.isEmpty || !model.history.isEmpty || !model.lastSessionEventAt.isEmpty
            || model.music.isDemo || model.music.source != nil || !model.music.lyrics.isEmpty {
            failures.append("退出演示后仍有演示数据")
        }
        let cpu = SystemMonitor.load([10, 40, 20, 0], [25, 50, 95, 0])
        if cpu != 25 || SystemMonitor.load([0,0,0,0], [0,0,0,0]) != nil {
            failures.append("CPU 差分异常")
        }
        let before = ["en0": SystemMonitor.Traffic(rx: 50, tx: 70)]
        let after = ["en0": SystemMonitor.Traffic(rx: 70, tx: 74)]
        let (down, up) = SystemMonitor.rates(before, after, seconds: 2)
        if down != 10 || up != 2 || SystemMonitor.rates(after, before, seconds: 2).0 != nil {
            failures.append("网络速率计数器异常")
        }
        return failures
    }
}
