import Foundation

enum IntegrationCLI {
    static func runIfNeeded() -> Bool {
        let argv = CommandLine.arguments
        guard argv.count >= 2, argv[1].hasPrefix("--macdeck-") else { return false }
        switch argv[1] {
        case "--macdeck-setup", "--macdeck-remove":
            if argv.count == 3, let provider = AIProvider(rawValue: argv[2]) {
                IntegrationSetup.run(provider, remove: argv[1] == "--macdeck-remove")
            }
        case "--macdeck-hook", "--macdeck-status", "--macdeck-status-pipe":
            // Large stdin or a slow status pipeline can reorder concurrent helpers.
            let started = Date()
            let pipe = argv[1] == "--macdeck-status-pipe"
            var data = Data()
            let maxBytes = 1_048_576
            while let part = try? FileHandle.standardInput.read(upToCount: 65536), !part.isEmpty {
                if pipe { try? FileHandle.standardOutput.write(contentsOf: part) }
                if data.count <= maxBytes { data.append(part) }
            }
            guard data.count <= maxBytes, let json = try? JSONSerialization.jsonObject(with: data) as? DeckJSON
            else { return true }
            if argv[1] == "--macdeck-hook" {
                if argv.count == 3, let provider = AIProvider(rawValue: argv[2]),
                   let event = IntegrationEvent.hook(json, provider: provider, now: started) {
                    LocalReceiver.publish(event)
                }
            } else if let event = IntegrationEvent.status(json, now: started) {
                LocalReceiver.publish(event)
                if !pipe, case .claude(let windows, _, _) = event {
                    let summary = windows.map { "\($0.title) 剩余 \(Int($0.remainingPercent.rounded()))%" }
                    print((["Claude Code"] + summary).joined(separator: " · "))
                }
            }
        default: break
        }
        return true
    }

    static func selfTest() -> [String] {
        var problems: [String] = []
        let now = Date()
        let future = now.timeIntervalSince1970 + 3600
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let daily: [DeckJSON] = (0..<7).map { (index: Int) -> DeckJSON in
            let day = Calendar.current.date(byAdding: .day, value: -index, to: now)!
            return ["startDate": formatter.string(from: day), "tokens": index + 1]
        }
        let result: DeckJSON = ["result": ["rateLimitsByLimitId": ["codex": [
            "primary": ["windowDurationMins": 300, "usedPercent": 42, "resetsAt": future],
            "secondary": ["usedPercent": 30, "resetsAt": 1]
        ]]]]
        let usage: DeckJSON = ["result": ["dailyUsageBuckets": daily]]
        let quota = CodexSource.interpret(limits: result, usage: usage, now: now)
        if quota.windows.count != 1 || quota.windows.first?.remainingPercent != 58 ||
            quota.dailyTokens != [7, 6, 5, 4, 3, 2, 1] || quota.issue != nil ||
            quota.todayTokens != 1 || quota.weekTokens != 28 { problems.append("Codex quota and daily usage") }
        var incomplete = daily
        incomplete.remove(at: 2)
        incomplete[0]["tokens"] = 0
        let partial = CodexSource.interpret(limits: result, usage: ["result": ["dailyUsageBuckets": incomplete]], now: now)
        if partial.dailyTokens != [7, 6, 5, 4, nil, 2, 0] || partial.todayTokens != 0 ||
            partial.weekTokens != nil || partial.issue != .partial { problems.append("Codex missing days and actual zero") }
        let missing = CodexSource.interpret(limits: ["error": ["message": "not logged in"]], usage: nil)
        if !missing.windows.isEmpty || missing.todayTokens != nil || missing.weekTokens != nil ||
            !missing.dailyTokens.isEmpty || missing.issue != .signedOut || missing.message == nil {
            problems.append("Signed-out account should have no stale data")
        }
        let status: DeckJSON = [
            "rate_limits": ["five_hour": ["used_percentage": 64.2, "resets_at": future],
                            "spend_limit": ["used_percentage": 101.2, "resets_at": future]],
            "context_window": ["total_input_tokens": 56, "total_output_tokens": 24]
        ]
        if case .claude(let windows, let tokens, _) = IntegrationEvent.status(status) {
            if windows.first?.usedPercent != 64.2 || windows.last?.remainingPercent != 0 || tokens != 80 {
                problems.append("Claude current usage")
            }
        } else { problems.append("Claude status line") }
        let input: DeckJSON = ["session_id": "secret-id", "hook_event_name": "PermissionRequest",
                               "prompt": "secret-prompt", "tool_input": ["command": "secret-command"]]
        guard case .session(let a) = IntegrationEvent.hook(input, provider: .codex),
              case .session(let b) = IntegrationEvent.hook(input, provider: .claude),
              let bytes = try? JSONEncoder().encode(IntegrationEvent.session(a))
        else { return problems + ["Hook parsing"] }
        if a.id == b.id || a.state != .waiting || b.state != .waiting ||
            String(decoding: bytes, as: UTF8.self).contains("secret") ||
            IntegrationHub.reducing([a, b], incoming: a).count != 2 {
            problems.append("Hook redaction, deduplication and provider isolation")
        }
        do {
            let original: DeckJSON = ["theme": "dark", "statusLine": ["type": "command", "command": "cat | custom", "padding": 2],
                                      "hooks": ["Stop": [["hooks": [["type": "command", "command": "external"]]]]]]
            for provider in AIProvider.allCases {
                let merged = try IntegrationSetup.edit(original, provider: provider, remove: false, executable: "/a b'c")
                let twice = try IntegrationSetup.edit(merged, provider: provider, remove: false, executable: "/a b'c")
                let restored = try IntegrationSetup.edit(twice, provider: provider, remove: true, executable: "/a b'c")
                if !(merged as NSDictionary).isEqual(to: twice) || !(restored as NSDictionary).isEqual(to: original) {
                    problems.append("Hook config roundtrip " + provider.rawValue)
                }
            }
        } catch { problems.append("Hook config rejected fixture") }
        return problems
    }
}
