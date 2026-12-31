import AppKit
import Combine
import Foundation

/// User-defined counters are intentionally separate from authenticated built-in providers.
struct CustomUsageAgent: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var fileURL: URL?
    var remainingPercent: Double?

    init(id: UUID = UUID(), name: String, fileURL: URL? = nil, remainingPercent: Double? = nil) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.fileURL = fileURL
        self.remainingPercent = remainingPercent
    }

    private var nameKey: String {
        name.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .filter { !$0.isWhitespace }
    }

    /// Syntactic validation only. Opening files belongs to the asynchronous reader.
    func validationError(in agents: [CustomUsageAgent]) -> String? {
        let key = nameKey
        if key.isEmpty || name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) {
            return "请输入有效名称，不含换行或隐藏字符"
        }
        if name.count > 24 || name.utf8.count > 192 { return "名称最多 24 个字符" }
        if ["codex", "claude", "claudecode"].contains(key) { return "该名称已由内置智能体使用" }
        if agents.contains(where: { $0.id != id && $0.nameKey == key }) { return "已有同名智能体" }
        if let fileURL {
            guard remainingPercent == nil else { return "请选择一种额度来源" }
            guard CustomUsageFile.isLocalJSON(fileURL) else { return "请选择本机 JSON 文件" }
        } else if let percent = remainingPercent {
            guard percent.isFinite, (0...100).contains(percent) else { return "剩余额度须在 0–100 之间" }
        } else { return "请输入剩余额度或选择 JSON 文件" }
        return nil
    }
}

struct CustomUsageSnapshot: Equatable, Sendable {
    var remainingPercent: Double?
    var resetsAt: Date?
    var todayTokens: Int?
    var weekTokens: Int?
    var updatedAt: Date?
    var message: String?
    var isRefreshing = false

    func valid(at now: Date) -> Self {
        guard let updatedAt else { return self } // Manual values have no expiry.
        guard updatedAt <= now.addingTimeInterval(5) else {
            return Self(message: "文件修改时间异常")
        }
        if let resetsAt, resetsAt <= now {
            return Self(message: "额度已重置，请更新文件")
        }
        if now.timeIntervalSince(updatedAt) >= CustomUsageFile.lifetime {
            return Self(message: "文件已过期，请更新数据")
        }
        if !Calendar.current.isDate(updatedAt, inSameDayAs: now) {
            var snapshot = self
            snapshot.todayTokens = nil
            snapshot.weekTokens = nil
            return snapshot
        }
        return self
    }
}

@MainActor
final class CustomUsageStore: ObservableObject {
    @Published private(set) var snapshots: [UUID: CustomUsageSnapshot] = [:]
    private var agents: [CustomUsageAgent] = []
    // Multiple labels can select the same file. Only surviving subscriptions may
    // keep a result or join a read after an edit, deletion or ID reuse.
    private var files: [URL: Set<UUID>] = [:]
    private var jobs: [URL: Task<Void, Never>] = [:]
    private var refreshAt: [URL: Date] = [:]
    private var alarm: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let reader: @Sendable (URL) async -> CustomUsageSnapshot
    private let interval: TimeInterval
    private let now: () -> Date

    init(interval: TimeInterval = 60, now: @escaping () -> Date = Date.init,
         reader: @escaping @Sendable (URL) async -> CustomUsageSnapshot = { await CustomUsageFile.read($0) }) {
        self.reader = reader
        self.interval = max(0.1, interval)
        self.now = now
    }

    deinit {
        jobs.values.forEach { $0.cancel() }
        alarm?.invalidate()
        for (center, token) in observers { center.removeObserver(token) }
    }

    func configure(_ agents: [CustomUsageAgent]) {
        guard agents != self.agents else { return }
        self.agents = agents
        var selected: [URL: Set<UUID>] = [:]
        var current: [UUID: CustomUsageSnapshot] = [:]
        let duplicates = Dictionary(grouping: agents, by: \.id).filter { $0.value.count > 1 }
        for agent in agents {
            let id = agent.id
            if duplicates[id] != nil {
                current[id] = .init(message: "配置标识重复，请重新添加")
            } else if let error = agent.validationError(in: agents) {
                current[id] = .init(message: error)
            } else if let url = agent.fileURL {
                selected[url, default: []].insert(id)
            } else {
                current[id] = .init(remainingPercent: agent.remainingPercent)
            }
        }
        for (url, ids) in files {
            guard let next = selected[url], let survivor = ids.intersection(next).first else {
                jobs.removeValue(forKey: url)?.cancel()
                refreshAt[url] = nil
                continue
            }
            for id in next { current[id] = snapshots[survivor] }
        }
        files = selected
        updateObservers()
        reconcile(current, requested: [])
    }

    func stop() { configure([]) }

    func refresh() { reconcile(snapshots, requested: Set(files.keys)) }

    func refreshDue() { reconcile(snapshots, requested: []) }

    private func reconcile(_ previous: [UUID: CustomUsageSnapshot], requested: Set<URL>) {
        let date = now()
        var current = previous
        for (url, ids) in files {
            let original = ids.first.flatMap { current[$0] }
            var value = original?.valid(at: date) ?? CustomUsageSnapshot()
            let expired = original?.updatedAt != nil && value.updatedAt == nil
            if jobs[url] == nil && (requested.contains(url) || expired || (refreshAt[url] ?? .distantPast) <= date) {
                refreshAt[url] = nil
                jobs[url] = Task { [weak self, reader] in
                    guard !Task.isCancelled else { return }
                    let result = await reader(url)
                    guard let self, !Task.isCancelled, let ids = self.files[url] else { return }
                    self.jobs[url] = nil
                    let stamp = self.now()
                    self.refreshAt[url] = stamp.addingTimeInterval(self.interval)
                    var next = self.snapshots
                    for id in ids { next[id] = result.valid(at: stamp) }
                    self.reconcile(next, requested: [])
                }
            }
            value.isRefreshing = jobs[url] != nil
            for id in ids { current[id] = value }
        }
        if current != snapshots { snapshots = current }
        schedule()
    }

    private func updateObservers() {
        if files.isEmpty {
            for (center, token) in observers { center.removeObserver(token) }
            observers.removeAll()
            return
        }
        guard observers.isEmpty else { return }
        func watch(_ center: NotificationCenter, _ event: Notification.Name) {
            let token = center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            observers.append((center, token))
        }
        watch(.default, .NSCalendarDayChanged)
        watch(.default, .NSSystemClockDidChange)
        watch(.default, .NSSystemTimeZoneDidChange)
        watch(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
    }

    private func schedule() {
        var next = refreshAt.values.min()
        for snapshot in snapshots.values {
            if let stamp = snapshot.updatedAt {
                let expiry = stamp.addingTimeInterval(CustomUsageFile.lifetime)
                next = min(next ?? expiry, expiry, snapshot.resetsAt ?? expiry)
            }
        }
        alarm?.invalidate()
        alarm = nil
        guard let next else { return }
        let deadline = Date().addingTimeInterval(max(0.01, next.timeIntervalSince(now())))
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, timer === self.alarm else { return }
                self.refreshDue()
            }
        }
        alarm = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
