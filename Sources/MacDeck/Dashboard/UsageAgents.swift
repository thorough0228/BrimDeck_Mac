import Foundation

/// Built-ins retain their existing enable flags. A slow or unavailable source
/// remains in the configured list, independently of its latest readings.
enum UsageAgent: Identifiable, Equatable {
    case builtin(AIProvider)
    case custom(CustomUsageAgent)

    var id: String {
        switch self {
        case .builtin(let provider): "builtin-" + provider.rawValue
        case .custom(let agent): "custom-" + agent.id.uuidString
        }
    }

    var name: String {
        switch self {
        case .builtin(let provider): provider.title
        case .custom(let agent): agent.name
        }
    }

    static func percent(_ value: Double) -> String {
        if value > 0 && value < 0.01 { return "<0.01%" }
        if value < 100 && value > 99.99 { return ">99.99%" }
        return value.formatted(.number.locale(Locale(identifier: "zh_CN")).precision(.fractionLength(0...2))) + "%"
    }
}

enum UsagePreview { case codex, claude, multiple, json, empty }

struct DataSources: Codable, Equatable {
    var codex = false
    var claude = false
    var sessions = false
    var monitor = true
    var customAgents: [CustomUsageAgent] = []
    func enabled(_ p: AIProvider) -> Bool { p == .codex ? codex : claude }
}

extension DataSources {
    private enum CodingKeys: String, CodingKey { case codex, claude, sessions, monitor, customAgents }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        codex = try values.decodeIfPresent(Bool.self, forKey: .codex) ?? false
        claude = try values.decodeIfPresent(Bool.self, forKey: .claude) ?? false
        sessions = try values.decodeIfPresent(Bool.self, forKey: .sessions) ?? false
        monitor = try values.decodeIfPresent(Bool.self, forKey: .monitor) ?? true
        // A malformed custom record must not invalidate another source or the v1 switches.
        let stored = (try? values.decode([StoredEntry].self, forKey: .customAgents)) ?? []
        for record in stored {
            guard let item = record.value, !customAgents.contains(where: { $0.id == item.id }),
                  item.validationError(in: customAgents) == nil else { continue }
            customAgents.append(item)
        }
    }

    private struct StoredEntry: Decodable {
        let value: CustomUsageAgent?
        init(from decoder: Decoder) throws { value = try? CustomUsageAgent(from: decoder) }
    }

    var agents: [UsageAgent] {
        AIProvider.allCases.filter(enabled).map(UsageAgent.builtin) + customAgents.map(UsageAgent.custom)
    }
}

struct AgentPages {
    let count: Int
    let index: Int
    let items: [UsageAgent]

    init(_ agents: [UsageAgent], index: Int, size: Int = 2) {
        count = max(1, (agents.count + size - 1) / size)
        self.index = min(count - 1, max(index, 0))
        items = Array(agents.dropFirst(self.index * size).prefix(size))
    }
}

@MainActor
extension DashboardModel {
    var usageAgents: [UsageAgent] {
        if isDemo { return AIProvider.allCases.map(UsageAgent.builtin) }
        return sources.agents
    }

    func remaining(_ agent: UsageAgent) -> Double? {
        switch agent {
        case .builtin(let p): return stale(p) ? nil : windows(p).first?.remainingPercent
        case .custom(let item):
            if let manual = item.remainingPercent { return manual }
            guard let value = customSnapshots[item.id]?.valid(at: now),
                  value.message == nil else { return nil }
            return value.remainingPercent
        }
    }

    func addBuiltin(_ provider: AIProvider) {
        guard !isDemo else { return }
        switch provider {
        case .codex: sources.codex = true
        case .claude: sources.claude = true
        }
    }

    func saveCustom(_ item: CustomUsageAgent, replacing original: CustomUsageAgent?) -> String? {
        guard !isDemo else { return "退出演示后可管理智能体" }
        var updated = item
        updated.name = updated.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = updated.validationError(in: sources.customAgents) { return error }
        if let original {
            guard let index = sources.customAgents.firstIndex(of: original), item.id == original.id else {
                return "这项配置已更改，请重新打开。"
            }
            sources.customAgents[index] = updated
        } else {
            guard !sources.customAgents.contains(where: { $0.id == updated.id }) else { return "智能体已存在" }
            sources.customAgents.append(updated)
        }
        return nil
    }

    func removeAgent(_ agent: UsageAgent) {
        guard !isDemo else { return }
        switch agent {
        case .builtin(.codex): sources.codex = false
        case .builtin(.claude): sources.claude = false
        case .custom(let item): sources.customAgents.removeAll { $0 == item }
        }
    }
}
