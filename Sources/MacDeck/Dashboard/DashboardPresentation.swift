import Foundation

enum SessionFilter: String, CaseIterable {
    case all = "全部", waiting = "待处理", running = "运行中", ended = "已结束"

    func includes(_ item: AISession) -> Bool {
        switch self {
        case .all: return true
        case .waiting: return item.state == .waiting
        case .running: return item.state == .running
        case .ended: return item.state == .finished || item.state == .failed
        }
    }
}

/// Preserve the local calendar even across DST and never slide yesterday's data into today.
struct TokenWeek {
    struct Day {
        let date: Date
        let count: Int?
    }

    let days: [Day]
    let total: Int?
    var today: Int? { days.last?.count }
    var missing: Int { days.filter { $0.count == nil }.count }

    init(_ quota: AIQuota?, now: Date, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: now)
        let current = quota.flatMap { calendar.isDate($0.updatedAt, inSameDayAs: now) ? $0 : nil }
        let series = current?.dailyTokens ?? []
        days = (0..<7).map { index in
            let raw = series.count == 7 ? series[index] : (index == 6 ? current?.todayTokens : nil)
            return Day(date: calendar.date(byAdding: .day, value: index - 6, to: start) ?? start,
                       count: raw.flatMap { $0 >= 0 ? $0 : nil })
        }
        // The service owns aggregation and overflow checks. Missing buckets invalidate the total.
        total = days.allSatisfy { $0.count != nil } ? current?.weekTokens : nil
    }
}

extension AIQuotaIssue {
    var title: String {
        switch self {
        case .cliMissing: "未找到客户端"
        case .signedOut: "需要登录"
        case .unsupported: "暂不支持"
        case .timeout: "读取超时"
        case .unavailable: "读取失败"
        case .partial: "部分缺失"
        case .waiting: "等待更新"
        }
    }

    var guidance: String {
        switch self {
        case .cliMissing: "请安装或更新 Codex 客户端，再刷新额度。"
        case .signedOut: "请先在 Codex 登录，再刷新额度。"
        case .unsupported: "请检查客户端版本和账号登录方式。"
        case .timeout, .unavailable: "请检查网络和登录状态后重试。"
        case .partial: "工具只返回了部分数据，缺失项显示为横线。"
        case .waiting: "等待工具下一次更新。"
        }
    }
}

/// Compute one wake-up for the next visible change. A collapsed panel still
/// shows quota rings, but only the usage page needs minute-by-minute labels.
struct DashboardClock: Equatable {
    var usage = false
    var sources = false

    func deadline(after now: Date, quotas: [AIProvider: AIQuota], events: [AIProvider: Date]) -> Date? {
        var next: Date?
        func consider(_ date: Date) {
            if date > now && date < (next ?? .distantFuture) { next = date }
        }
        if (usage || sources) && (!quotas.isEmpty || (sources && !events.isEmpty)),
           let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end {
            consider(midnight)
        }
        for quota in quotas.values {
            let expiry = quota.updatedAt.addingTimeInterval(900)
            guard expiry > now else { continue }
            consider(expiry)
            for window in quota.windows {
                guard let reset = window.resetsAt, reset > now else { continue }
                consider(reset)
                if usage {
                    let minutes = ceil(reset.timeIntervalSince(now) / 60)
                    // Above a day, countdown() shows hours rather than minutes.
                    let displayed = minutes >= 1440 ? floor(minutes / 60) * 60 : minutes
                    consider(reset.addingTimeInterval(-(displayed - 1) * 60))
                }
            }
        }
        return next
    }
}
