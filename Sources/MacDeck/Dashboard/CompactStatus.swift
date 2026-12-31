import SwiftUI

enum CompactChoice: String, CaseIterable {
    case automatic = "自动", planner = "计划", weather = "天气", transfer = "中转文件数", unread = "未读数"
}

/// Resolve the text and destination together. Looking up a route must not
/// acknowledge an alert, wake a service, or alter another window's selection.
struct CompactSummary: Equatable {
    let title: String
    var caption: String? = nil
    var icon: String? = nil
    var attention = false
    var route: CompactRoute? = nil

    static func plan(_ text: String?, target: PlannerSummaryTarget?) -> Self? {
        guard let target, let text, !text.isEmpty else { return nil }
        let section: PlannerSection
        switch target.kind {
        case .events: section = .events
        case .todos: section = .todos
        case .note: section = .note
        }
        let route = CompactRoute.planner(date: target.day, section: section)
        if section == .note { return Self(title: "今日便签", icon: "note.text", route: route) }
        if let split = text.range(of: " · ") {
            return Self(title: String(text[split.upperBound...]), caption: String(text[..<split.lowerBound]), route: route)
        }
        return Self(title: text, route: route)
    }

    static func weather(_ report: WeatherReport?, stale: Bool) -> Self? {
        guard !stale, let report, let value = report.temperature, value.isFinite else { return nil }
        return Self(title: WeatherDisplay.temperature(value), icon: report.symbol, route: .weather)
    }
}

extension DashboardModel {
    func compactRoute(right: Bool) -> CompactRoute? {
        right ? compactSummary.route : .usage(index: 0)
    }

    private var compactSelection: CompactSummary? {
        switch compactChoice {
        case .automatic: return nil
        case .planner: return CompactSummary.plan(planner.summary, target: planner.summaryTarget)
        case .weather: return .weather(weather.report, stale: weather.isStale)
        case .transfer:
            guard !transfer.files.isEmpty else { return nil }
            return CompactSummary(title: "\(transfer.files.count) 文件", icon: "tray.full", route: .transferFiles)
        case .unread:
            guard inbox.unreadCount > 0 else { return nil }
            return CompactSummary(title: "\(inbox.unreadCount) 未读", icon: "bell", route: .notifications)
        }
    }

    var compactSummary: CompactSummary {
        // The demo always includes a synthetic waiting session. Let visitors
        // preview the other choices without mutating any of those fixtures.
        if isDemo, let selected = compactSelection { return selected }
        if waiting > 0 {
            return CompactSummary(title: "\(waiting) 待处理", icon: "bell.fill", attention: true, route: .sessions)
        }
        if CompactView.timerDue(inbox.items) {
            return CompactSummary(title: "时间到", icon: "alarm.fill", attention: true, route: .notifications)
        }
        if let item = inbox.items.first(where: { !$0.isRead && $0.planDate != nil }), let date = item.planDate {
            return CompactSummary(title: item.title, caption: "日程提醒", attention: true,
                                  route: .planner(date: AgendaDisplay.calendar.startOfDay(for: date), section: .events))
        }
        if let index = lowAgentIndex {
            return CompactSummary(title: "额度低", icon: "exclamationmark.circle", attention: true,
                                  route: .usage(index: index / 2))
        }
        if let selected = compactSelection { return selected }
        if let notice, notice.count < 6 {
            let session = notice == AISessionState.failed.title || notice == AISessionState.finished.title
            return CompactSummary(title: notice, route: session ? .sessions : nil)
        }
        if running > 0 { return CompactSummary(title: "\(running) 运行", icon: "waveform", route: .sessions) }
        if let plan = CompactSummary.plan(planner.summary, target: planner.summaryTarget) { return plan }
        if inbox.unreadCount > 0 {
            return CompactSummary(title: "\(inbox.unreadCount) 未读", icon: "bell", route: .notifications)
        }
        return CompactSummary(title: "MacDeck")
    }
}

struct CompactStatus: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var inbox: InboxModel
    @ObservedObject var planner: PlannerModel
    @ObservedObject var weather: WeatherModel
    @ObservedObject var transfer: TransferModel

    var body: some View {
        let status = model.compactSummary
        let tint = status.attention ? Ink.amber : Ink.mint
        let stacked = status.caption != nil || model.isDemo
        VStack(spacing: 0) {
            if stacked {
                HStack(spacing: 3) {
                    if model.isDemo { Text("演示").foregroundStyle(Ink.amber) }
                    if let caption = status.caption { Text(verbatim: caption).foregroundStyle(tint) }
                }.font(.system(size: 9.5, weight: .medium)).monospacedDigit()
            }
            HStack(spacing: 4) {
                if let icon = status.icon { Image(systemName: icon).foregroundStyle(tint) }
                Text(verbatim: status.title).monospacedDigit().truncationMode(.tail)
            }
            .font(.system(size: stacked ? 10.5 : 11.5, weight: .semibold, design: .rounded))
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}
