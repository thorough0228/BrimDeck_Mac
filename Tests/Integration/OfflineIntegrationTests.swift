import Foundation

/// Dedicated test executable. Every directory, request and payload is synthetic.
@main
struct OfflineIntegrationTests {
    static func main() async {
        if CommandLine.arguments.dropFirst().first == "--macdeck-status-pipe" {
            _ = IntegrationCLI.runIfNeeded()
            return
        }
        do {
            // Exercise the synchronous main-run-loop IPC harness before the first async suspension.
            try run()
            try await checkCustomUsage()
            let missing = await CodexSource.request(locate: { nil })
            precondition(missing.issue == .cliMissing && missing.windows.isEmpty && missing.message?.contains("未找到") == true)
            print("PASS · unavailable CLI")
            try await checkLifecycle()
        } catch {
            print("FAIL · \(error)")
            exit(1)
        }
    }

    @MainActor private static func run() throws {
        let errors = IntegrationCLI.selfTest() + MachineSample.enhancedSelfTest()
        precondition(errors.isEmpty, errors.joined(separator: ", "))
        print("PASS · quota, session, privacy and merge fixtures")
        let manager = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp/md-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: root) }

        for provider in AIProvider.allCases {
            let file = root.appendingPathComponent(provider.rawValue + ".json")
            let original = Data(#"{"theme":"dark","statusLine":{"type":"command","command":"cat","padding":1},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"custom"}]}]}}"#.utf8)
            try original.write(to: file)
            try IntegrationSetup.update(file: file, provider: provider, remove: false, confirm: { _ in false }, report: { _ in })
            let cancelled = try Data(contentsOf: file)
            precondition(cancelled == original)
            for remove in [false, false, true] {
                try IntegrationSetup.update(file: file, provider: provider, remove: remove, confirm: { $0 }, report: { _ in })
            }
            let restored = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! NSDictionary
            let expected = try JSONSerialization.jsonObject(with: original) as! NSDictionary
            let backups = try manager.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(provider.rawValue) && $0.hasSuffix(".bak") }
            precondition(expected == restored && backups.count == 2)
        }
        print("PASS · private setup preview, cancellation, backup, idempotence and restoration")

        let originalLine = ["type": "command", "command": "tr '[a-z]' '[A-Z]'", "padding": 2] as DeckJSON
        let config = try IntegrationSetup.edit(["statusLine": originalLine], provider: .claude, remove: false,
                                               executable: Bundle.main.executableURL!.path)
        let command = (config["statusLine"] as! DeckJSON)["command"] as! String
        let passthrough = Process()
        passthrough.executableURL = URL(fileURLWithPath: "/bin/sh")
        passthrough.arguments = ["-c", "printf fixture | { " + command + "\n}"]
        let captured = Pipe()
        passthrough.standardOutput = captured
        try passthrough.run()
        let stdout = captured.fileHandleForReading.readDataToEndOfFile()
        passthrough.waitUntilExit()
        precondition(passthrough.terminationStatus == 0 && String(decoding: stdout, as: UTF8.self) == "FIXTURE")
        print("PASS · existing Claude status command receives unmodified bytes")

        checkCounters()
        checkDailyUsage()
        try checkCodex()
        try checkChannel(root)
    }

    private static func checkCounters() {
        let reset = SystemMonitor.load([300, 50, 150, 0], [1, 2, 3, 0])
        let rollover = SystemMonitor.load([UInt32.max - 4, 0, 20, 0], [5, 0, 50, 0])
        precondition(reset == nil && rollover == 25)
        let before = ["en0": SystemMonitor.Traffic(rx: 500, tx: 900), "en1": .init(rx: 100, tx: 300)]
        let after = ["en0": SystemMonitor.Traffic(rx: 1, tx: 1), "en1": .init(rx: 400, tx: 500),
                     "en2": .init(rx: 231, tx: 888)]
        let rates = SystemMonitor.rates(before, after, seconds: 2)
        precondition(rates.0 == 150 && rates.1 == 100)
        precondition(SystemMonitor.rates(before, after, seconds: .infinity).0 == nil)
        print("PASS · CPU counter reset and rollover, changing network interfaces and invalid intervals")
    }

    private static func checkDailyUsage() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2028, month: 3, day: 2, hour: 12))!
        let dates = ["2028-02-25", "2028-02-26", "2028-02-27", "2028-02-28", "2028-02-29", "2028-03-01", "2028-03-02"]
        let limits: DeckJSON = ["result": ["accountId": "one", "rateLimits": ["primary": ["usedPercent": 0]]]]
        func read(_ daily: [DeckJSON], date: Date = now, account: String = "one") -> AIQuota {
            CodexSource.interpret(limits: limits, usage: ["result": ["accountId": account, "dailyUsageBuckets": daily]], now: date)
        }
        let days: [DeckJSON] = dates.enumerated().map { ["startDate": $0.element, "tokens": $0.offset] }
        let complete = read(Array(days.reversed()) + [days[1]])
        precondition(complete.dailyTokens == [0, 1, 2, 3, 4, 5, 6] && complete.issue == nil)
        precondition(complete.weekTokens == 21 && complete.todayTokens == 6)
        let next = read(days, date: calendar.date(byAdding: .day, value: 1, to: now)!)
        precondition(next.dailyTokens == [1, 2, 3, 4, 5, 6, nil] && next.todayTokens == nil && next.weekTokens == nil)
        let mixed = read(days, account: "two")
        precondition(mixed.windows.isEmpty && mixed.dailyTokens.isEmpty && mixed.issue == .unavailable)
        let conflict = read(days + [["startDate": dates[2], "tokens": 9], days[2]])
        precondition(conflict.dailyTokens == [0, 1, nil, 3, 4, 5, 6] && conflict.weekTokens == nil && conflict.issue == .partial)
        var invalid = days
        invalid[5]["tokens"] = true
        invalid[4]["tokens"] = -1
        invalid[3]["tokens"] = 0.25
        invalid[2]["tokens"] = NSNull()
        invalid[1]["startDate"] = dates[1] + "Tinvalid"
        invalid[6]["startDate"] = ISO8601DateFormatter().string(from: now)
        precondition(read(invalid).dailyTokens == [0, nil, nil, nil, nil, nil, 6])
        var large = days
        large[0]["tokens"] = Int.max
        precondition(read(large).weekTokens == nil && read(large).todayTokens == 6)
        let zero = read(dates.map { ["startDate": $0, "tokens": 0] })
        precondition(zero.weekTokens == 0 && zero.todayTokens == 0 && zero.issue == nil)
        let offline = CodexSource.interpret(limits: ["error": ["message": "network offline secret-path"]], usage: nil)
        precondition(offline.issue == .unavailable && offline.message?.contains("secret") == false)
        let unsupported = CodexSource.interpret(limits: ["error": ["code": -32601]], usage: nil)
        precondition(unsupported.issue == .unsupported)
        let denied = CodexSource.interpret(limits: limits, usage: ["error": ["message": "no account"]])
        precondition(denied.windows.isEmpty && denied.issue == .signedOut)
        let malformed = AIQuota(provider: .codex, windows: [], dailyTokens: [1, 2])
        precondition(malformed.dailyTokens.isEmpty)
        print("PASS · seven local dates, leap day, rollover, zero, conflicts, overflow and sanitized diagnostics")
    }

    private static func checkCodex() throws {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withFullDate]
        iso.timeZone = .current
        let today = iso.string(from: Date())
        let handshake = """
        read -r initLine
        case "$initLine" in *'"version":"1.3.0"'*) ;; *) exit 1 ;; esac
        echo '{"id":1,"result":{"userAgent":"fake-v1"}}'
        read -r ready
        read -r limits
        read -r usage
        echo '{"method":"notification","params":{}}'
        """
        func mock(_ replies: [String], timeout: TimeInterval = 2) throws -> AIQuota {
            let script = ([handshake] + replies).joined(separator: "\n")
            let client = try StdioClient(executable: URL(fileURLWithPath: "/bin/sh"),
                                         arguments: ["-c", script], timeout: timeout)
            defer { client.stop() }
            return try CodexSource.fetch(client)
        }
        let usage = #"echo '{"id":3,"result":{"dailyUsageBuckets":[{"startDate":"\#(today)","tokens":378}]}}'"#
        let limits = #"echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":12.5,"windowDurationMins":300}}}}'"#
        let routing = #"echo '{"method":"account/updated","params":{"reason":"workspaceRoutingReady"}}'"#
        let data = try mock([usage, routing, limits])
        precondition(data.dailyTokens == [nil, nil, nil, nil, nil, nil, 378] && data.issue == .partial)
        precondition(data.windows.first?.remainingPercent == 87.5 && data.todayTokens == 378 && data.weekTokens == nil)
        let switched = try mock([limits, #"echo '{"method":"account/updated","params":{"reason":"unknown"}}'"#, usage])
        precondition(switched.windows.isEmpty && switched.todayTokens == nil && switched.message != nil)
        let signedOut = try mock([usage, #"echo '{"id":2,"error":{"code":401}}'"#])
        precondition(signedOut.todayTokens == nil && signedOut.issue == .signedOut && signedOut.message?.contains("登录") == true)
        let loggedOut = try mock([limits, #"echo '{"method":"account/updated","params":{"authMode":null}}'"#, usage])
        precondition(loggedOut.windows.isEmpty && loggedOut.issue == .signedOut)
        let optionalMissing = try mock([limits])
        precondition(optionalMissing.windows == data.windows && optionalMissing.todayTokens == nil)
        let start = ProcessInfo.processInfo.systemUptime
        let silent = try mock([limits, "read -r idle"], timeout: 6)
        precondition(ProcessInfo.processInfo.systemUptime - start < 4)
        precondition(silent.windows == data.windows && silent.issue == .partial && silent.message?.contains("超时") == true)
        let usageOnly = try mock([usage])
        precondition(usageOnly.todayTokens == 378 && usageOnly.windows.isEmpty && usageOnly.issue == .partial)
        let oldCLI = try mock([limits, #"echo '{"id":3,"error":{"code":-32601}}'"#])
        precondition(oldCLI.windows == data.windows && oldCLI.dailyTokens.isEmpty && oldCLI.issue == .partial)
        do {
            _ = try mock([])
            preconditionFailure("Unexpected success after disconnect")
        } catch StdioClient.Failure.protocolError {}
        do {
            _ = try mock(["read -r idle"], timeout: 0.25)
            preconditionFailure("Expected timeout")
        } catch StdioClient.Failure.timeout {}
        let invalid = try mock([
            #"echo '{"id":3,"result":{"dailyUsageBuckets":[{"startDate":"\#(today)","tokens":true}]}}'"#,
            #"echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":33,"resetsAt":"invalid"}}}}'"#
        ])
        precondition(invalid.windows.isEmpty && invalid.todayTokens == nil)
        let conflict = try mock([
            #"echo '{"id":3,"result":{"dailyUsageBuckets":[{"startDate":"\#(today)","tokens":1},{"startDate":"\#(today)","tokens":2}]}}'"#,
            limits
        ])
        precondition(conflict.todayTokens == nil && conflict.weekTokens == nil)
        print("PASS · app-server ordering, account changes, sign-out, missing data, disconnect and timeout")
    }

    @MainActor private static func checkLifecycle() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("md-test-" + UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: root) }
        let cli = root.appendingPathComponent("mock")
        try Data("#!/bin/sh\nread -r init\nread -r block\n".utf8).write(to: cli)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let timeout = await CodexSource.request(locate: { cli }, timeout: 0.25)
        precondition(timeout.issue == .timeout && timeout.windows.isEmpty)
        let slow = Task { await CodexSource.request(locate: { cli }) }
        try await Task.sleep(for: .milliseconds(100))
        slow.cancel()
        let cancelled = await slow.value
        precondition(cancelled.issue == .waiting && cancelled.dailyTokens.isEmpty)

        var calls = 0
        var oldContinuation: CheckedContinuation<AIQuota, Never>?
        let fixture = AIQuota(provider: .codex, windows: [], todayTokens: 7, weekTokens: 28,
                              dailyTokens: [1, 2, 3, 4, 5, 6, 7])
        let hub = IntegrationHub {
            calls += 1
            switch calls {
            case 1: return fixture
            case 2: return await withCheckedContinuation { oldContinuation = $0 }
            case 3: return AIQuota(provider: .codex, windows: [], issue: .signedOut)
            case 4: return AIQuota(provider: .codex, windows: [], todayTokens: 10,
                                   updatedAt: Date().addingTimeInterval(-172800))
            default: return fixture
            }
        }
        func waitForResult() async throws {
            for _ in 0..<100 where hub.isRefreshing { try await Task.sleep(for: .milliseconds(10)) }
            precondition(!hub.isRefreshing)
        }
        hub.configure(codex: true, claude: false, sessions: false)
        precondition(hub.nextWake == nil && hub.isRefreshing)
        hub.refresh()
        try await waitForResult()
        precondition((295...301).contains(hub.nextWake?.timeIntervalSinceNow ?? 0))
        precondition(calls == 1 && hub.quotas[.codex]?.weekTokens == 28)
        hub.tick(now: Calendar.current.date(byAdding: .day, value: 1, to: Date())!)
        precondition(hub.isRefreshing && hub.quotas[.codex] == nil)
        for _ in 0..<100 where oldContinuation == nil { try await Task.sleep(for: .milliseconds(10)) }
        precondition(calls == 2 && oldContinuation != nil)
        hub.configure(codex: false, claude: false, sessions: false)
        precondition(!hub.isRefreshing && hub.quotas.isEmpty)
        hub.configure(codex: true, claude: false, sessions: false)
        try await waitForResult()
        oldContinuation?.resume(returning: fixture)
        await Task.yield()
        precondition(hub.quotas[.codex]?.issue == .signedOut && hub.quotas[.codex]?.todayTokens == nil)
        hub.refresh()
        try await waitForResult()
        precondition(hub.quotas[.codex]?.issue == .waiting && hub.quotas[.codex]?.todayTokens == nil)
        hub.tick(clockChanged: true)
        try await waitForResult()
        precondition(calls == 5 && hub.quotas[.codex]?.dailyTokens == fixture.dailyTokens)
        hub.configure(codex: false, claude: false, sessions: false)
        hub.tick(clockChanged: true)
        precondition(!hub.isRefreshing && hub.quotas.isEmpty)
        precondition(hub.nextWake == nil)
        print("PASS · CLI timeout and cancellation, one refresh, midnight, late result after re-enable and wake retry")
    }

    @MainActor private static func checkChannel(_ root: URL) throws {
        var received: IntegrationEvent?
        let event = IntegrationEvent.claude(windows: [], tokens: 327, updatedAt: Date())
        do {
            let receiver = try LocalReceiver(directory: root) { received = $0 }
            precondition(LocalReceiver.publish(event, directory: root))
            withExtendedLifetime(receiver) {
                let until = Date().addingTimeInterval(1)
                while received == nil && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            }
            precondition(received == event)
        } catch {
            print("The local Unix datagram could not be opened. Retry on a Mac outside a restricted build sandbox.")
            throw error
        }
        precondition(!LocalReceiver.publish(event, directory: root))
        print("PASS · private Unix datagram, same-user receipt and closed-listener fallback")

        let hub = IntegrationHub(channelDirectory: root)
        do {
            let occupied = try LocalReceiver(directory: root) { _ in }
            withExtendedLifetime(occupied) {
                hub.configure(codex: false, claude: true, sessions: true)
                precondition(hub.listenerError != nil && hub.lastSessionEventAt.isEmpty && hub.quotas.isEmpty)
                precondition((14...16).contains(hub.nextWake?.timeIntervalSinceNow ?? 0))
            }
        }
        hub.tick()
        precondition(hub.listenerError == nil && hub.lastSessionEventAt.isEmpty && hub.quotas.isEmpty)
        hub.configure(codex: false, claude: true, sessions: true)
        precondition(hub.listenerError == nil)
        var changes = 0
        hub.onChange = { changes += 1 }
        precondition(hub.nextWake == nil)
        for i in 1...40 {
            hub.tick(now: Date().addingTimeInterval(Double(i * 15)))
            hub.configure(codex: false, claude: true, sessions: true)
        }
        precondition(changes == 0 && hub.nextWake == nil)
        print("PASS · 600 simulated idle seconds, 40 former poll intervals, 0 callbacks and 0 armed deadlines")
        let early = Date()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        let latest = Date()
        // The wire field uses Unix seconds. Date.addingTimeInterval advances
        // Apple's reference epoch instead and can land one ULP before reset.
        let resetSeconds = latest.timeIntervalSince1970 + 60
        let reset = Date(timeIntervalSince1970: resetSeconds)
        let status: DeckJSON = [
            "rate_limits": ["five_hour": ["used_percentage": 10],
                            "seven_day": ["used_percentage": 45, "resets_at": resetSeconds],
                            "spend_limit": ["used_percentage": 120]],
            "context_window": ["total_input_tokens": 32, "total_output_tokens": 10]
        ]
        let update = IntegrationEvent.status(status, now: latest)!
        let done = AISession(id: "codex-1", provider: .codex, state: .finished, updatedAt: latest)
        let older = AISession(id: done.id, provider: .codex, state: .waiting, updatedAt: early)
        let future = AISession(id: done.id, provider: .codex, state: .waiting, updatedAt: latest.addingTimeInterval(3600))
        for message in [IntegrationEvent.session(done), .session(older), .session(done), .session(future),
                        update, .claude(windows: [], tokens: 1, updatedAt: early)] {
            precondition(LocalReceiver.publish(message, directory: root))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        precondition(changes == 2 && hub.sessions == [done] && hub.quotas[.claude]?.sessionTokens == 42)
        precondition(hub.quotas[.claude]?.windows.map(\.remainingPercent) == [90, 55, 0])
        precondition(hub.lastSessionEventAt == [.codex: latest] && hub.quotas[.claude]?.updatedAt == latest)
        let running = AISession(id: "claude-2", provider: .claude, state: .running, updatedAt: early)
        precondition(LocalReceiver.publish(.session(running), directory: root))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        precondition(hub.lastSessionEventAt == [.codex: latest, .claude: early])
        precondition(hub.quotas[.claude]?.windows[1].resetsAt == reset && hub.nextWake == reset)
        let beforeReset = changes
        hub.tick(now: Date(timeIntervalSinceReferenceDate: reset.timeIntervalSinceReferenceDate.nextDown))
        precondition(hub.nextWake == reset && changes == beforeReset && hub.quotas[.claude]?.windows.count == 3)
        hub.tick(now: reset)
        precondition(changes == beforeReset + 1 && hub.quotas[.claude]?.windows.count == 2)
        precondition(hub.nextWake == latest.addingTimeInterval(600))
        hub.tick(now: latest.addingTimeInterval(599.999))
        precondition(hub.sessions.contains(done))
        hub.tick(now: latest.addingTimeInterval(600))
        precondition(hub.sessions == [running])
        let afterCompletion = changes
        precondition(LocalReceiver.publish(.session(older), directory: root))
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        precondition(changes == afterCompletion && hub.sessions == [running])
        hub.tick(now: latest.addingTimeInterval(901))
        precondition(hub.sessions.count == 1 && hub.sessions.first?.state == .unknown)
        precondition(hub.nextWake == early.addingTimeInterval(3600))
        hub.tick(now: latest.addingTimeInterval(3600))
        precondition(hub.nextWake == nil && hub.sessions.isEmpty)
        precondition(hub.lastSessionEventAt[.codex] == latest && hub.quotas[.claude]?.windows.count == 2)
        hub.configure(codex: false, claude: true, sessions: false)
        precondition(hub.sessions.isEmpty && hub.lastSessionEventAt.isEmpty && hub.quotas[.claude] != nil)
        precondition(LocalReceiver.publish(.session(done), directory: root))
        precondition(LocalReceiver.publish(.claude(windows: [], tokens: nil, updatedAt: Date()), directory: root))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        precondition(hub.lastSessionEventAt.isEmpty && hub.quotas[.claude]?.issue == .waiting)
        hub.configure(codex: false, claude: false, sessions: true)
        precondition(LocalReceiver.publish(.session(done), directory: root))
        precondition(LocalReceiver.publish(.claude(windows: [], tokens: 111, updatedAt: Date()), directory: root))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        precondition(hub.quotas.isEmpty && hub.sessions.isEmpty && hub.lastSessionEventAt.isEmpty)
        hub.configure(codex: false, claude: true, sessions: false)
        let start = Date()
        let short = AIWindow(title: "5 小时", usedPercent: 3, resetsAt: start.addingTimeInterval(0.35))
        let baseline = changes
        precondition(LocalReceiver.publish(.claude(windows: [short], tokens: 0, updatedAt: start), directory: root))
        let timeout = start.addingTimeInterval(2)
        while changes < baseline + 2 && Date() < timeout {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        precondition(changes == baseline + 2 && hub.quotas[.claude]?.windows.isEmpty == true)
        precondition(hub.nextWake == start.addingTimeInterval(900))
        let expected = changes
        hub.tick(now: start.addingTimeInterval(900))
        hub.tick(now: start.addingTimeInterval(901))
        precondition(changes == expected + 1 && hub.nextWake == nil)
        print("PASS · live one-shot alarm on synthetic reset, single stale transition and no residual timer")
        hub.configure(codex: false, claude: false, sessions: false)
        precondition(hub.nextWake == nil)
        precondition(hub.sessions.isEmpty && !LocalReceiver.publish(event, directory: root))
        print("PASS · listener recovery, per-provider timestamps, expiry, duplicate datagrams and independent shutdown")
    }
}
