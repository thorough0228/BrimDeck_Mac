import Foundation
import Combine

struct InboxItem: Identifiable, Equatable {
    let id: String
    let title: String
    let detail: String
    var date: Date
    var isRead: Bool
    let isSession: Bool
    var planDate: Date? = nil
    var snoozeBefore: Date? = nil
    var planDue: Date? = nil
}

struct PendingAlert: Identifiable, Equatable {
    let id: String
    let date: Date
}

@MainActor
final class InboxModel: ObservableObject {
    @Published private(set) var isDemo = false
    @Published private(set) var status = ""
    @Published private(set) var isLoading = false
    @Published private(set) var items: [InboxItem] = []
    @Published private(set) var pending: [PendingAlert] = []
    @Published private(set) var systemEnabled = false
    var unreadCount: Int { items.filter { !$0.isRead }.count }

    private let alerts: SystemAlerting
    private let now: () -> Date
    private var timer: Task<Void, Never>?
    private(set) var timerDeadline: Date?
    private var authorization: Task<Void, Never>?
    private var seen: [String] = []
    private var activePlans: [String: Date] = [:]
    static let snoozeChoices = [5, 10, 15, 30]
    // The planner owns the single alarm, so a wake always checks the latest
    // occurrence, title and end time before delivering a postponed reminder.
    var onSnooze: (() -> Void)?
    private struct Postponement {
        let due: Date
        let until: Date
    }
    private var snoozed: [String: Postponement] = [:]
    private var stopped = false

    // App countdown IDs survive toggles. Each system registration gets a fresh
    // token so that a late cancellation cannot remove a re-enabled banner.
    private var registrations: [String: String] = [:]
    private var scheduling: [String: Task<Void, Never>] = [:]

    private struct RealInbox {
        var items: [InboxItem]
        var pending: [PendingAlert]
        var systemEnabled: Bool
        var status: String
        var activePlans: [String: Date]
        var snoozed: [String: Postponement]
        var deferred: Set<String> = []
    }
    private var saved: RealInbox?

    init(alerts: SystemAlerting? = nil, now: @escaping () -> Date = Date.init) {
        self.alerts = alerts ?? SystemAlerts()
        self.now = now
    }

    deinit {
        timer?.cancel()
        authorization?.cancel()
        scheduling.values.forEach { $0.cancel() }
    }

    func setVisible(_ visible: Bool) {
        if !visible && isLoading {
            cancelAuthorization()
            status = "已停止开启系统提醒"
        }
        if visible { stopped = false }
        if !stopped { reconcile() }
    }

    func setDemo(_ demo: Bool) {
        stopped = false
        guard isDemo != demo else { return }
        cancelAuthorization()
        timer?.cancel()
        timer = nil
        timerDeadline = nil
        if demo {
            saved = RealInbox(items: items, pending: pending, systemEnabled: systemEnabled, status: status,
                              activePlans: activePlans, snoozed: snoozed)
            activePlans = [:]
            snoozed = [:]
            let time = now()
            items = [
                InboxItem(id: "sample-a", title: "Codex", detail: "待处理", date: time.addingTimeInterval(-90),
                          isRead: false, isSession: true),
                InboxItem(id: "sample-b", title: "计时提醒", detail: "时间到了", date: time.addingTimeInterval(-420),
                          isRead: false, isSession: false),
                InboxItem(id: "sample-c", title: "Claude Code", detail: "已完成", date: time.addingTimeInterval(-1050),
                          isRead: true, isSession: true),
                InboxItem(id: "sample-d", title: "Codex", detail: "失败", date: time.addingTimeInterval(-1900),
                          isRead: true, isSession: true)
            ]
            pending = [PendingAlert(id: "sample-alert", date: time.addingTimeInterval(900))]
            systemEnabled = false
            status = "演示模式 · 仅模拟提醒"
            isDemo = true
        } else if let real = saved {
            isDemo = false
            items = real.items
            pending = real.pending
            systemEnabled = real.systemEnabled
            status = real.status
            activePlans = real.activePlans
            snoozed = real.snoozed
            saved = nil
            reconcile()
            for alert in pending where real.deferred.contains(alert.id) { schedule(alert) }
            return
        }
        reconcile()
    }

    func stop() {
        stopped = true
        timer?.cancel()
        timer = nil
        timerDeadline = nil
        cancelAuthorization()
        cancelBanners()
        saved = nil
        isDemo = false
        systemEnabled = false
        items = []
        pending = []
        seen = []
        activePlans = [:]
        snoozed = [:]
        onSnooze = nil
        status = ""
    }

    func receive(key: String, title: String, detail: String, at: Date) {
        guard !stopped, !isDemo, !key.isEmpty, key.utf8.count <= 512,
              at.timeIntervalSinceReferenceDate.isFinite, !seen.contains(key) else { return }
        seen.append(key)
        if seen.count > 256 { seen.removeFirst() }
        insert(InboxItem(id: UUID().uuidString, title: String(title.prefix(48)), detail: String(detail.prefix(64)),
                         date: at, isRead: false, isSession: true))
    }

    private func insert(_ item: InboxItem) {
        var rows = items
        rows.insert(item, at: rows.firstIndex(where: { $0.date <= item.date }) ?? rows.endIndex)
        items = Array(rows.prefix(100))
    }

    /// Active reminders follow occurrences. Refreshing a title keeps its read state.
    /// Closing a row suppresses it until the occurrence ends or is rescheduled.
    @discardableResult func syncPlanAlerts(_ alerts: [InboxItem], demo: Bool) -> Date? {
        guard !stopped, demo == isDemo else { return nil }
        let time = now()
        let incoming = Dictionary(alerts.map { ($0.id, $0) }, uniquingKeysWith: { left, _ in left })
        var rows = items.compactMap { existing -> InboxItem? in
            guard existing.planDate != nil else { return existing }
            guard var fresh = incoming[existing.id], existing.planDue == fresh.planDue else { return nil }
            fresh.isRead = existing.isRead
            fresh.date = existing.date
            return fresh
        }
        for (id, delay) in snoozed {
            guard var row = incoming[id], row.planDue == delay.due,
                  let limit = row.snoozeBefore, delay.until < limit, time < limit else {
                snoozed[id] = nil
                continue
            }
            if delay.until <= time {
                row.date = delay.until
                row.isRead = false
                rows.append(row)
                snoozed[id] = nil
            }
        }
        // Changing only the lead time keeps the occurrence ID but creates a new alert.
        rows.append(contentsOf: incoming.values.filter { activePlans[$0.id] != ($0.planDue ?? $0.date) })
        activePlans = incoming.mapValues { $0.planDue ?? $0.date }
        rows.sort { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        let next = Array(rows.prefix(100))
        if next != items { items = next }
        return snoozed.values.map(\.until).min()
    }

    func canSnooze(_ id: String, minutes: Int) -> Bool {
        guard !stopped, onSnooze != nil, Self.snoozeChoices.contains(minutes),
              let item = items.first(where: { $0.id == id }), item.planDue != nil,
              let limit = item.snoozeBefore else { return false }
        return now().addingTimeInterval(Double(minutes) * 60) < limit
    }

    func snoozeUnavailableReason(_ id: String) -> String? {
        guard items.first(where: { $0.id == id })?.planDate != nil else { return "仅日程提醒可延后" }
        return Self.snoozeChoices.contains { canSnooze(id, minutes: $0) }
            ? nil : "延后时间须早于本次日程结束和下次重复提醒"
    }

    @discardableResult func snooze(_ id: String, minutes: Int) -> Bool {
        guard canSnooze(id, minutes: minutes), let item = items.first(where: { $0.id == id }),
              let due = item.planDue, let limit = item.snoozeBefore else { return false }
        let until = now().addingTimeInterval(Double(minutes) * 60)
        guard until < limit else { return false }
        snoozed[id] = Postponement(due: due, until: until)
        remove(id)
        onSnooze?()
        return true
    }

    func markRead(_ id: String) {
        if let index = items.firstIndex(where: { $0.id == id }) { items[index].isRead = true }
    }

    func markRead(_ ids: Set<String>) {
        items = items.map { var row = $0; if ids.contains(row.id) { row.isRead = true }; return row }
    }

    func markAllRead() {
        items = items.map { var item = $0; item.isRead = true; return item }
    }

    func remove(_ id: String) { items.removeAll { $0.id == id } }
    func remove(_ ids: Set<String>) { items.removeAll { ids.contains($0.id) } }
    func clearRead() { items.removeAll { $0.isRead } }

    func remind(inMinutes minutes: Int) {
        guard !stopped else { return }
        guard (1...1440).contains(minutes) else { status = "请设 1 至 1440 分钟"; return }
        reconcile()
        guard pending.count < 16 else { status = "最多 16 条待发提醒"; return }
        let alert = PendingAlert(id: UUID().uuidString, date: now().addingTimeInterval(Double(minutes) * 60))
        pending.append(alert)
        pending.sort { $0.date < $1.date }
        armTimer()
        status = isDemo ? "已创建模拟提醒" : "已设定 \(minutes) 分钟提醒"
        if !isDemo && systemEnabled { schedule(alert) }
    }

    func cancel(_ id: String) {
        guard pending.contains(where: { $0.id == id }) else { return }
        pending.removeAll { $0.id == id }
        if !isDemo {
            scheduling.removeValue(forKey: id)?.cancel()
            if let token = registrations.removeValue(forKey: id) { alerts.cancel(ids: [token]) }
        }
        armTimer()
        status = "已取消提醒"
    }

    // One continuous-clock sleep for the nearest deadline, even with all panels
    // hidden. A wake or visibility change catches up every elapsed wall deadline.
    private func armTimer() {
        guard timerDeadline != pending.first?.date else { return }
        timer?.cancel()
        timer = nil
        timerDeadline = pending.first?.date
        guard let deadline = pending.first?.date else { return }
        let delay = max(0.05, deadline.timeIntervalSince(now()))
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            self?.timerDeadline = nil
            self?.timer = nil
            self?.reconcile()
        }
    }

    private func reconcile() {
        let date = now()
        let due = pending.prefix { $0.date <= date }
        if !due.isEmpty {
            pending.removeFirst(due.count)
            for alert in due {
                if !isDemo {
                    // Let already registered system notifications deliver independently.
                    registrations[alert.id] = nil
                    scheduling[alert.id] = nil
                }
                insert(InboxItem(id: alert.id, title: "计时提醒", detail: "时间到了", date: alert.date,
                                 isRead: false, isSession: false))
            }
            status = isDemo ? "模拟提醒已到时" : "计时提醒已到时"
        }
        armTimer()
    }

    func enableSystem() {
        guard !stopped, !systemEnabled, !isLoading else { return }
        if isDemo { systemEnabled = true; status = "仅模拟横幅，不发送"; return }
        isLoading = true
        status = "等待通知授权…"
        authorization = Task { [weak self, alerts] in
            guard !Task.isCancelled else { return }
            let granted = (try? await alerts.authorize()) == true
            guard !Task.isCancelled, let self else { return }
            self.authorization = nil
            self.isLoading = false
            self.systemEnabled = granted
            self.status = granted ? "系统提醒已开启" : "仅站内提醒，请检查系统通知权限"
            if granted {
                self.reconcile()
                for alert in self.pending { self.schedule(alert) }
            }
        }
    }

    func disableSystem() {
        cancelAuthorization()
        if !isDemo { cancelBanners() }
        systemEnabled = false
        status = isDemo ? "模拟横幅已关闭" : "仅站内提醒"
    }

    private func cancelAuthorization() {
        authorization?.cancel()
        authorization = nil
        if isLoading { status = ""; isLoading = false }
    }

    private func cancelBanners() {
        scheduling.values.forEach { $0.cancel() }
        scheduling.removeAll()
        if !registrations.isEmpty { alerts.cancel(ids: Array(registrations.values)) }
        registrations.removeAll()
    }

    private func schedule(_ alert: PendingAlert) {
        let id = alert.id
        guard registrations[id] == nil, !isDemo, systemEnabled else { return }
        let token = UUID().uuidString
        registrations[id] = token
        scheduling[id] = Task { [weak self, alerts] in
            guard !Task.isCancelled, self?.registrations[id] == token else { return }
            guard self?.isDemo == false else {
                // The real countdown is parked before this task even started.
                self?.saved?.deferred.insert(id)
                self?.registrations[id] = nil
                self?.scheduling[id] = nil
                return
            }
            do {
                try await alerts.schedule(id: token, at: alert.date)
                if Task.isCancelled { alerts.cancel(ids: [token]); return }
            } catch {
                guard !Task.isCancelled, let self, self.registrations[id] == token else { return }
                self.registrations[id] = nil
                let message = "横幅未安排，请检查权限后重新开启"
                if self.isDemo { self.saved?.status = message } else { self.status = message }
            }
            self?.scheduling[id] = nil
        }
    }

    static func selfTest() -> [String] {
        var time = Date(timeIntervalSince1970: 1000)
        let model = InboxModel(now: { time })
        defer { model.stop() }
        for _ in 0...1 { model.receive(key: "sample", title: "Codex", detail: "待处理", at: time) }
        guard model.unreadCount == 1 else { return ["会话提醒去重失败"] }
        model.remind(inMinutes: 1)
        model.setDemo(true)
        time.addTimeInterval(61)
        model.setDemo(false)
        guard model.pending.isEmpty, model.unreadCount == 2, model.items.first?.isSession == false
        else { return ["计时提醒隔离异常"] }
        model.markAllRead()
        model.clearRead()
        return model.items.isEmpty ? [] : ["已读清理异常"]
    }
}
