import AppKit

/// Owns one collector and one local receiver irrespective of the number of panels.
@MainActor
final class IntegrationHub {
    var onChange: (() -> Void)?
    private(set) var quotas: [AIProvider: AIQuota] = [:]
    private(set) var sessions: [AISession] = []
    private(set) var lastSessionEventAt: [AIProvider: Date] = [:]
    private(set) var isRefreshing = false
    private(set) var listenerError: String?
    private var codexEnabled = false
    private var claudeSince: Date?, sessionsSince: Date?
    private let channelDirectory: URL?
    private let readCodex: @MainActor () async -> AIQuota
    private var receiver: LocalReceiver?
    private var fetch: Task<Void, Never>?
    private var timer: Timer?
    private(set) var nextWake: Date?
    private var nextStale: Date?
    private var retryAt: Date?
    // Retain only event timestamps, including recently evicted/completed rows.
    private var latest: [String: Date] = [:]
    private var refreshAfter = Date.distantPast
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(channelDirectory: URL? = nil, readCodex: @escaping @MainActor () async -> AIQuota = { await CodexSource.request() }) {
        self.channelDirectory = channelDirectory
        self.readCodex = readCodex
    }

    deinit {
        fetch?.cancel()
        timer?.invalidate()
        for (center, token) in observers { center.removeObserver(token) }
    }

    private func observeClockChanges() {
        guard observers.isEmpty else { return }
        func observe(_ center: NotificationCenter, _ name: Notification.Name) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick(clockChanged: true) }
            }
            observers.append((center, token))
        }
        observe(.default, .NSCalendarDayChanged)
        observe(.default, .NSSystemTimeZoneDidChange)
        observe(.default, .NSSystemClockDidChange)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
    }

    private func startReceiverIfNeeded() {
        guard receiver == nil, claudeSince != nil || sessionsSince != nil else { return }
        do {
            receiver = try LocalReceiver(directory: channelDirectory) { [weak self] event in
                self?.receive(event)
            }
            listenerError = nil
            retryAt = nil
        } catch {
            listenerError = "本机通道不可用，请检查目录权限或退出重复运行的 MacDeck"
            retryAt = Date().addingTimeInterval(15)
        }
    }

    private func schedule(now: Date = Date()) {
        // Healthy sockets use DispatchSource. Only recovery, expiry and Codex
        // refresh have deadlines. Coalesce coincident changes into one delivery.
        var dates: [Date] = []
        if let retryAt { dates.append(retryAt) }
        if codexEnabled && !isRefreshing { dates.append(refreshAfter) }
        for entry in sessions {
            let age: TimeInterval
            switch entry.state {
            case .finished, .failed: age = 600
            case .unknown: age = 3600
            default: age = 900
            }
            dates.append(entry.updatedAt.addingTimeInterval(age))
        }
        var signals = Array(lastSessionEventAt.values)
        for quota in quotas.values {
            signals.append(quota.updatedAt)
            dates += quota.windows.compactMap(\.resetsAt)
        }
        nextStale = signals.map { $0.addingTimeInterval(900) }.filter { $0 > now }.min()
        if let nextStale { dates.append(nextStale) }
        let deadline = dates.min()
        guard deadline != nextWake else { return }
        timer?.invalidate()
        timer = nil
        nextWake = deadline
        guard let deadline else { return }
        let alarm = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] fired in
            MainActor.assumeIsolated {
                guard let self, self.timer === fired else { return }
                self.nextWake = nil
                self.timer = nil
                self.tick()
            }
        }
        alarm.tolerance = 0.5
        timer = alarm
        RunLoop.main.add(alarm, forMode: .common)
    }

    private func cancelRefresh() {
        fetch?.cancel()
        fetch = nil
        isRefreshing = false
        quotas.removeValue(forKey: .codex)
    }

    func configure(codex: Bool, claude: Bool, sessions: Bool) {
        guard codexEnabled != codex || (claudeSince != nil) != claude ||
                (sessionsSince != nil) != sessions || listenerError != nil else { return }
        codexEnabled = codex
        let now = Date()
        claudeSince = claude ? (claudeSince ?? now) : nil
        sessionsSince = sessions ? (sessionsSince ?? now) : nil
        if !codex { cancelRefresh() }
        if !claude { quotas.removeValue(forKey: .claude) }
        if !sessions {
            self.sessions.removeAll()
            lastSessionEventAt.removeAll()
            latest.removeAll()
        }
        if claude || sessions {
            startReceiverIfNeeded()
        } else {
            receiver = nil
            listenerError = nil
            retryAt = nil
        }
        if codex || claude || sessions {
            observeClockChanges()
        } else {
            for (center, token) in observers { center.removeObserver(token) }
            observers.removeAll()
        }
        if codex && !isRefreshing && quotas[.codex] == nil { refresh(); return }
        schedule()
        onChange?()
    }

    func refresh() {
        guard codexEnabled, !isRefreshing else { return }
        isRefreshing = true
        // A refresh may follow a login change. Never merge with a previous snapshot.
        quotas.removeValue(forKey: .codex)
        fetch = Task { [weak self, readCodex] in
            guard !Task.isCancelled else { return }
            let result = await readCodex()
            guard let self, !Task.isCancelled, self.codexEnabled else { return }
            self.fetch = nil
            self.isRefreshing = false
            guard Calendar.current.isDateInToday(result.updatedAt) else {
                self.quotas[.codex] = AIQuota(provider: .codex, windows: [], message: "日期已变化，请刷新", issue: .waiting)
                self.refreshAfter = Date().addingTimeInterval(15)
                self.schedule()
                self.onChange?()
                return
            }
            self.quotas[.codex] = result
            self.refreshAfter = Date().addingTimeInterval(300)
            self.schedule()
            self.onChange?()
        }
        schedule()
        onChange?()
    }

    private func receive(_ event: IntegrationEvent) {
        let now = Date()
        switch event {
        case .session(let entry):
            guard let sessionsSince, entry.updatedAt >= sessionsSince, entry.state != .unknown,
                  !entry.id.isEmpty, entry.id.utf8.count <= 256 else { return }
            let key = entry.provider.rawValue + ":" + entry.id
            guard entry.updatedAt > (latest[key] ?? .distantPast) else { return }
            let next = Self.reducing(sessions, incoming: entry, now: now)
            guard next != sessions else { return }
            sessions = next
            if latest.count >= 256, let oldest = latest.min(by: { $0.value < $1.value }) {
                latest[oldest.key] = nil
            }
            latest[key] = entry.updatedAt
            lastSessionEventAt[entry.provider] = max(lastSessionEventAt[entry.provider] ?? .distantPast, entry.updatedAt)
        case .claude(let windows, let tokens, let updatedAt):
            guard let claudeSince, updatedAt >= claudeSince, updatedAt <= now,
                  now.timeIntervalSince(updatedAt) < 900,
                  updatedAt > (quotas[.claude]?.updatedAt ?? .distantPast) else { return }
            // Recheck decoded values before they reach countdown and gauge calculations.
            guard windows.count <= IntegrationEvent.claudeLimits.count, (tokens ?? 0) >= 0 else { return }
            let valid = windows.compactMap { window -> AIWindow? in
                guard window.title == "消费超限" || IntegrationEvent.claudeLimits.contains(where: { $0.1 == window.title })
                else { return nil }
                return AIWindow.read(window.title, used: window.usedPercent,
                                     reset: window.resetsAt?.timeIntervalSince1970, now: now,
                                     isSpendLimit: window.title == "消费超限")
            }
            guard valid.count == windows.count, Set(valid.map(\.title)).count == valid.count else { return }
            let waiting = valid.isEmpty && tokens == nil
            let issue: AIQuotaIssue? = waiting ? .waiting : (valid.isEmpty || tokens == nil ? .partial : nil)
            let message = waiting ? "已收到状态栏，等待 Claude Code 新响应" :
                (valid.isEmpty ? "此响应未提供有效额度" : (tokens == nil ? "未收到当前上下文计数" : nil))
            quotas[.claude] = AIQuota(provider: .claude, windows: valid, updatedAt: updatedAt,
                                      message: message, sessionTokens: tokens, issue: issue)
        }
        schedule(now: now)
        onChange?()
    }

    nonisolated static func reducing(_ sessions: [AISession], incoming: AISession, now: Date = Date()) -> [AISession] {
        let lifetime: TimeInterval = [.finished, .failed].contains(incoming.state) ? 600 : 900
        guard (0..<lifetime).contains(now.timeIntervalSince(incoming.updatedAt)),
              !sessions.contains(where: { $0.id == incoming.id && $0.updatedAt >= incoming.updatedAt })
        else { return sessions }
        var result = sessions.filter { $0.id != incoming.id }
        result.append(incoming)
        result.sort { lhs, rhs in
            if lhs.state == .waiting && rhs.state != .waiting { return true }
            if lhs.state != .waiting && rhs.state == .waiting { return false }
            return lhs.updatedAt > rhs.updatedAt
        }
        return Array(result.prefix(48))
    }

    func tick(now: Date = Date(), clockChanged: Bool = false) {
        let priorError = listenerError
        let priorSessions = sessions
        let priorQuotas = quotas
        let stale = nextStale.map { now >= $0 } ?? false
        startReceiverIfNeeded()
        latest = latest.filter { now.timeIntervalSince($0.value) < 900 }
        sessions = sessions.compactMap { item in
            let age = now.timeIntervalSince(item.updatedAt)
            if age >= 3600 || (age >= 600 && [.failed, .finished].contains(item.state)) { return nil }
            var current = item
            if age >= 900 { current.state = .unknown }
            return current
        }
        if codexEnabled && clockChanged { cancelRefresh() }
        var expiredCodex = clockChanged
        for provider in AIProvider.allCases {
            guard var quota = quotas[provider] else { continue }
            let previousCount = quota.windows.count
            quota.windows.removeAll { ($0.resetsAt ?? .distantFuture) <= now }
            if previousCount != quota.windows.count {
                if quota.windows.isEmpty {
                    quota.message = "额度已重置，等待更新"
                    quota.issue = .waiting
                }
                expiredCodex = expiredCodex || provider == .codex
            }
            if provider == .codex && !Calendar.current.isDate(quota.updatedAt, inSameDayAs: now) {
                quota.dailyTokens = []
                quota.todayTokens = nil
                quota.weekTokens = nil
                expiredCodex = true
            }
            quotas[provider] = quota
        }
        if codexEnabled && !isRefreshing && (expiredCodex || now >= refreshAfter) { refresh(); return }
        schedule(now: now)
        if priorError != listenerError || priorSessions != sessions || priorQuotas != quotas || stale {
            onChange?()
        }
    }

    static func setupCommand(_ provider: AIProvider, remove: Bool = false) -> String {
        IntegrationSetup.terminalCommand(provider, remove: remove)
    }

    @discardableResult
    static func open(_ provider: AIProvider) -> Bool {
        let workspace = NSWorkspace.shared
        let ids = provider == .codex
            ? ["com.openai.codex", "com.openai.chat"]
            : ["com.anthropic.claudefordesktop"]
        let terminalIDs = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable"]
        for id in ids + terminalIDs {
            if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
                if existing.activate(options: []) { return true }
            }
        }
        for id in ids + ["com.apple.Terminal"] {
            if let url = workspace.urlForApplication(withBundleIdentifier: id) {
                workspace.openApplication(at: url, configuration: .init())
                return true
            }
        }
        return false
    }
}
