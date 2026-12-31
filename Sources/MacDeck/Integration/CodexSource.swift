import Foundation
import Darwin

enum CodexSource {
    static func executable() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let env = ProcessInfo.processInfo.environment
        let installed = [
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex", home + "/.local/bin/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        ]
        let path = (env["PATH"] ?? "").split(separator: ":").filter { $0.first == "/" }.map { String($0) + "/codex" }
        return (installed + path).first(where: FileManager.default.isExecutableFile(atPath:)).map {
            URL(fileURLWithPath: $0)
        }
    }

    static func request(locate: () -> URL? = executable, timeout: TimeInterval = 12) async -> AIQuota {
        guard let url = locate() else { return failure(.cliMissing, "未找到 Codex，请安装或更新后刷新") }
        do {
            try Task.checkCancellation()
            let client = try StdioClient(executable: url, timeout: timeout)
            defer { client.stop() }
            return try fetch(client)
        } catch is CancellationError { return failure(.waiting, "已暂停更新") }
        catch StdioClient.Failure.timeout { return failure(.timeout, "查询超时，请检查网络后刷新") }
        catch { return failure(.unavailable, "无法连接 Codex，请更新客户端后重试") }
    }

    private static func failure(_ issue: AIQuotaIssue, _ message: String, now: Date = Date()) -> AIQuota {
        AIQuota(provider: .codex, windows: [], updatedAt: now, message: message, issue: issue)
    }

    static func fetch(_ client: StdioClient) throws -> AIQuota {
        try client.send(["id": 1, "method": "initialize", "params": [
            "clientInfo": ["name": "macdeck", "title": "MacDeck", "version": "1.4.1"],
            "capabilities": ["experimentalApi": false]
        ]])
        let initialized = try client.receive()
        guard jsonInteger(initialized["id"]) == 1 else { throw StdioClient.Failure.protocolError }
        if let issue = endpointIssue(initialized) { return diagnosis(issue, now: Date()) }
        guard initialized["result"] is DeckJSON
        else { throw StdioClient.Failure.protocolError }
        try client.send(["method": "initialized"])
        try client.send(["id": 2, "method": "account/rateLimits/read"])
        try client.send(["id": 3, "method": "account/usage/read"])
        var limits: DeckJSON?, usage: DeckJSON?
        var usageDeadline: TimeInterval?
        var timedOut = false
        do {
            while limits == nil || usage == nil {
                let response = try client.receive(watchingAccount: true, until: usageDeadline)
                // A startup notification can precede both results. Never combine
                // replies across an account change, even when only one succeeded.
                if response["method"] as? String == "account/updated" {
                    if (response["params"] as? DeckJSON)?["authMode"] is NSNull {
                        return diagnosis(.signedOut, now: Date())
                    }
                    if limits != nil || usage != nil {
                        return failure(.unavailable, "Codex 账号状态已变化，请刷新")
                    }
                    continue
                }
                switch jsonInteger(response["id"]) {
                case 2 where limits == nil:
                    limits = response
                    // Keep one fixed grace period even if unrelated messages keep arriving.
                    usageDeadline = ProcessInfo.processInfo.systemUptime + 1.5
                case 3 where usage == nil: usage = response
                default: continue
                }
                if endpointIssue(response) == .signedOut { return diagnosis(.signedOut, now: Date()) }
            }
        } catch {
            // Older tools sometimes omit the optional activity response.
            if error is CancellationError || (limits == nil && usage == nil) { throw error }
            if case StdioClient.Failure.timeout = error { timedOut = true }
        }
        return interpret(limits: limits, usage: usage, timedOut: timedOut)
    }

    // Do not expose stderr, server error strings or account identifiers to the panel.
    private static func endpointIssue(_ reply: DeckJSON?) -> AIQuotaIssue? {
        guard let error = reply?["error"] as? DeckJSON else { return nil }
        let code = jsonInteger(error["code"])
        let detail = (error["message"] as? String ?? "").lowercased()
        func mentions(_ words: [String]) -> Bool { words.contains(where: detail.contains) }
        if code == 401 || mentions(["not logged", "not signed", "login required", "log in", "sign in",
                                    "authentication required", "unauthorized", "unauthenticated", "401",
                                    "no account", "not authenticated", "token expired", "signed out"]) {
            return .signedOut
        }
        if code == -32601 || mentions(["api key", "apikey", "not supported", "unsupported",
                                       "method not found", "unknown method", "requires chatgpt"]) {
            return .unsupported
        }
        if code == 408 || code == 504 || mentions(["timeout", "timed out"]) { return .timeout }
        if mentions(["login", "authentication failed"]) { return .signedOut }
        return .unavailable
    }

    private static func diagnosis(_ issue: AIQuotaIssue, now: Date) -> AIQuota {
        switch issue {
        case .signedOut: return failure(issue, "请先在 Codex 登录，再刷新", now: now)
        case .unsupported: return failure(issue, "请更新 Codex 或换用支持查询的账号", now: now)
        case .timeout: return failure(issue, "查询超时，请检查网络后刷新", now: now)
        default: return failure(.unavailable, "查询失败，请检查网络和登录后重试", now: now)
        }
    }

    static func interpret(limits: DeckJSON?, usage: DeckJSON?, now: Date = Date(), timedOut: Bool = false) -> AIQuota {
        let limitIssue = endpointIssue(limits)
        let usageIssue = endpointIssue(usage)
        if limitIssue == .signedOut || usageIssue == .signedOut { return diagnosis(.signedOut, now: now) }
        let result = limitIssue == nil ? limits?["result"] as? DeckJSON : nil
        let activity = usageIssue == nil ? usage?["result"] as? DeckJSON : nil
        if let a = result?["accountId"] as? String, let b = activity?["accountId"] as? String, a != b {
            return failure(.unavailable, "Codex 账号状态已变化，请刷新", now: now)
        }
        let buckets = result?["rateLimitsByLimitId"] as? DeckJSON
        let quota = (buckets?["codex"] as? DeckJSON) ?? (result?["rateLimits"] as? DeckJSON)
        let windows = ["primary", "secondary"].compactMap { key -> AIWindow? in
            guard let window = quota?[key] as? DeckJSON else { return nil }
            let minutes = jsonInteger(window["windowDurationMins"])
            let title: String
            if let minutes, minutes > 0 {
                if minutes % 1440 == 0 { title = String(minutes / 1440) + " 天" }
                else if minutes % 60 == 0 { title = String(minutes / 60) + " 小时" }
                else { title = String(minutes) + " 分钟" }
            } else { title = key == "primary" ? "主额度" : "次额度" }
            return AIWindow.read(title, used: window["usedPercent"], reset: window["resetsAt"], now: now)
        }
        let series = dailyCounts(activity?["dailyUsageBuckets"] as? [Any] ?? [], now: now)
        let total = weeklyTotal(series)
        let message: String?
        if windows.isEmpty && !series.contains(where: { $0 != nil }) {
            if let issue = limitIssue ?? usageIssue { return diagnosis(issue, now: now) }
            if timedOut { return diagnosis(.timeout, now: now) }
            return failure(.unavailable, "暂无有效数据，请确认账号和版本后刷新", now: now)
        } else if windows.isEmpty {
            message = limitIssue == .unsupported ? "账号或版本不支持额度查询" : "未收到有效额度，请刷新"
        } else if total != nil {
            message = nil
        } else if usageIssue == .unsupported {
            message = "暂不支持每日统计，请检查账号或版本"
        } else if timedOut || usageIssue == .timeout {
            message = "每日统计超时，请稍后刷新"
        } else if activity == nil {
            message = "未收到每日统计，请检查网络后刷新"
        } else {
            message = "近七日数据不完整，仅显示已知日期"
        }
        return AIQuota(provider: .codex, windows: windows, todayTokens: series.last ?? nil, weekTokens: total,
                       updatedAt: now, message: message, dailyTokens: series, issue: message == nil ? nil : .partial)
    }

    private static func weeklyTotal(_ days: [Int?]) -> Int? {
        guard days.count == 7 else { return nil }
        var sum = 0
        for day in days {
            guard let day, day <= Int.max - sum else { return nil }
            sum += day
        }
        return sum
    }

    private static func dailyCounts(_ buckets: [Any], now: Date) -> [Int?] {
        guard !buckets.isEmpty else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        // Calendar arithmetic keeps a local day intact across DST and month boundaries.
        let keys = (-6...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: now).map { formatter.string(from: $0) }
        }
        guard keys.count == 7 else { return [] }
        let iso = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var counts = [Int?](repeating: nil, count: 7)
        var conflicts = Set<Int>()
        for case let bucket as DeckJSON in buckets {
            guard let raw = bucket["startDate"] as? String,
                  let count = jsonInteger(bucket["tokens"]), count >= 0 else { continue }
            let key: String
            if raw.utf8.count == 10 {
                key = raw
            } else if let instant = iso.date(from: raw) ?? fractional.date(from: raw) {
                key = formatter.string(from: instant)
            } else { continue }
            guard let index = keys.firstIndex(of: key) else { continue }
            if let previous = counts[index], previous != count { conflicts.insert(index) }
            counts[index] = count
        }
        for index in conflicts { counts[index] = nil }
        return counts
    }
}

/// A short-lived child with private stdio. There is no listening port, shell evaluation or stderr logging.
final class StdioClient {
    enum Failure: Error { case timeout, protocolError }
    private let child = Process()
    private let input = Pipe(), output = Pipe()
    private let deadline: TimeInterval
    private var pending = Data()

    init(executable: URL, arguments: [String] = ["app-server"], timeout: TimeInterval = 12) throws {
        deadline = ProcessInfo.processInfo.systemUptime + timeout
        child.executableURL = executable
        child.arguments = arguments
        child.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try child.run()
    }

    func stop() {
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        if child.isRunning {
            child.terminate()
            let child = self.child
            DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                if child.isRunning { kill(child.processIdentifier, SIGKILL) }
            }
        }
    }

    func send(_ payload: DeckJSON) throws {
        try Task.checkCancellation()
        var data = try JSONSerialization.data(withJSONObject: payload)
        data.append(10)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    func receive(watchingAccount: Bool = false, until: TimeInterval? = nil) throws -> DeckJSON {
        let deadline = min(self.deadline, until ?? self.deadline)
        let fd = output.fileHandleForReading.fileDescriptor
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            if let end = pending.firstIndex(of: 10) {
                let line = pending[..<end]
                pending.removeSubrange(...end)
                guard let response = try? JSONSerialization.jsonObject(with: line) as? DeckJSON else { continue }
                if watchingAccount, response["method"] as? String == "account/updated" {
                    let params = response["params"] as? DeckJSON
                    if params?["reason"] as? String != "workspaceRoutingReady" { return response }
                }
                guard jsonInteger(response["id"]) != nil, response["method"] == nil else { continue }
                return response
            }
            guard pending.count < 4_194_304 else { throw Failure.protocolError }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let result = poll(&pfd, 1, 150)
            if result == 0 || (result < 0 && errno == EINTR) { continue }
            guard result > 0 else { throw Failure.protocolError }
            var buffer = [UInt8](repeating: 0, count: 8192)
            let n = read(fd, &buffer, buffer.count)
            guard n > 0 else { throw Failure.protocolError }
            pending.append(contentsOf: buffer.prefix(n))
        }
        throw Failure.timeout
    }
}
