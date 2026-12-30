import Foundation

enum AIProvider: String, CaseIterable, Codable {
    case codex, claude
    var title: String { self == .codex ? "Codex" : "Claude Code" }
}

struct AIWindow: Equatable, Codable {
    let title: String
    let usedPercent: Double
    let resetsAt: Date?
    var remainingPercent: Double { max(0, min(100, 100 - usedPercent)) }
    var isExpired: Bool { resetsAt.map { $0 <= Date() } ?? false }
}

enum AIQuotaIssue: Equatable {
    case cliMissing, signedOut, unsupported, timeout, unavailable, partial, waiting
}

struct AIQuota: Equatable {
    let provider: AIProvider
    var windows: [AIWindow]
    var todayTokens: Int?
    var weekTokens: Int?
    var updatedAt: Date
    var message: String?
    var sessionTokens: Int?
    /// Local calendar dates, oldest first. Empty means no series, nil means unknown.
    var dailyTokens: [Int?] {
        didSet { if !dailyTokens.isEmpty && dailyTokens.count != 7 { dailyTokens = [] } }
    }
    var issue: AIQuotaIssue?

    init(provider: AIProvider, windows: [AIWindow], todayTokens: Int? = nil,
         weekTokens: Int? = nil, updatedAt: Date = Date(), message: String? = nil,
         sessionTokens: Int? = nil, dailyTokens: [Int?] = [], issue: AIQuotaIssue? = nil) {
        self.provider = provider
        self.windows = windows
        self.todayTokens = todayTokens
        self.weekTokens = weekTokens
        self.updatedAt = updatedAt
        self.message = message
        self.sessionTokens = sessionTokens
        self.dailyTokens = dailyTokens.count == 7 ? dailyTokens : []
        self.issue = issue
    }
}

enum AISessionState: String, Codable { case running, waiting, finished, failed, unknown }

struct AISession: Identifiable, Equatable, Codable {
    let id: String
    let provider: AIProvider
    var state: AISessionState
    var updatedAt: Date

    init(id: String, provider: AIProvider, state: AISessionState, updatedAt: Date = Date()) {
        self.id = id
        self.provider = provider
        self.state = state
        self.updatedAt = updatedAt
    }
}
