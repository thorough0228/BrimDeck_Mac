import Foundation

/// Offline interaction checks use only in-memory rows and the isolated demo.
@MainActor
enum InboxChecks {
    static func run() -> [String] {
        var failures: [String] = []
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let inbox = InboxModel(now: { now })
        defer { inbox.stop() }
        for n in 0..<9 {
            inbox.receive(key: "scope-\(n)", title: "Codex \(n)", detail: "待处理", at: now)
        }
        inbox.receive(key: "other", title: "Claude Code", detail: "待处理", at: now)
        inbox.receive(key: "other-state", title: "Codex", detail: "失败", at: now)
        let plan = InboxItem(id: "plan-a", title: "日程", detail: "进行中", date: now,
                             isRead: false, isSession: false, planDate: now)
        inbox.syncPlanAlerts([plan], demo: false)
        inbox.remind(inMinutes: 1)
        now.addTimeInterval(61)
        inbox.setVisible(true)
        guard InboxFilter.Kind.allCases.map({ InboxFilter(kind: $0).matches(inbox.items).count }) == [13, 11, 1, 1],
              !InboxFilter(query: "  ").active, InboxFilter(query: "无匹配结果").matches(inbox.items).isEmpty else {
            return ["通知来源、空查询或无匹配筛选错误"]
        }

        let first = DeckState(), second = DeckState()
        first.inboxFilter = InboxFilter(kind: .sessions, query: " cODEX  待处理 ", unreadOnly: true)
        second.inboxFilter = InboxFilter(kind: .timer)
        let filtered = InboxResults(items: inbox.items, filter: first.inboxFilter)
        guard filtered.last == 2, filtered.page(0).count == 4, filtered.page(2).count == 1,
              filtered.unread.count == 9, filtered.read.isEmpty, filtered.scope == "筛选结果" else {
            return ["通知组合查询或跨页未读数量错误"]
        }
        inbox.markRead(filtered.unread)
        first.inboxFilter.unreadOnly = false
        let snapshot = InboxResults(items: inbox.items, filter: first.inboxFilter)
        if snapshot.read.count != 9 || !snapshot.unread.isEmpty || inbox.unreadCount != 4 ||
            second.inboxFilter.matches(inbox.items).count != 1 {
            failures.append("跨页标记影响了筛选外通知或另一屏筛选")
        }

        // Notifications received later, even if already read by another screen,
        // and new reminders with the original ID must not be cleared.
        inbox.receive(key: "late", title: "Codex", detail: "待处理", at: now)
        inbox.markAllRead()
        guard var revised = snapshot.rows.first else { return failures + ["待清理通知缺失"] }
        revised.date.addTimeInterval(1)
        if !snapshot.clearable(in: [revised]).isEmpty { failures.append("重复提醒的新版本可能被误删") }
        inbox.remove(snapshot.clearable(in: inbox.items))
        let after = InboxResults(items: inbox.items, filter: first.inboxFilter)
        if inbox.items.count != 5 || after.read.count != 1 || after.last != 0 || after.page(2).count != 1 ||
            after.page(-1).first?.id != after.page(0).first?.id {
            failures.append("筛选清除误删后来消息、隐藏项或未回落到有效页")
        }
        let all = InboxResults(items: inbox.items, filter: InboxFilter())
        if all.scope != "全部通知" || all.read.count != 5 { failures.append("清空筛选未恢复全部范围") }
        inbox.setDemo(true)
        if !all.clearable(in: inbox.items).isEmpty { failures.append("演示复用了真实通知选择") }
        inbox.setDemo(false)
        if inbox.items != all.rows { failures.append("离开演示后真实通知丢失") }

        let demo = DashboardModel()
        demo.isDemo = true
        demo.start()
        defer { demo.stop() }
        let box = demo.inbox
        guard let reminder = box.items.first(where: { $0.planDate != nil }),
              let session = box.items.first(where: \.isSession),
              InboxModel.snoozeChoices == [5, 10, 15, 30],
              box.snoozeUnavailableReason(session.id) != nil,
              !box.snooze(session.id, minutes: 5),
              box.canSnooze(reminder.id, minutes: 5), box.snoozeUnavailableReason(reminder.id) == nil else {
            return failures + ["日程延后时长或不可用提示异常"]
        }
        let original = box.items
        let pending = box.pending
        if !box.snooze(reminder.id, minutes: 5) || box.items != original.filter({ $0.id != reminder.id })
            || box.pending != pending || box.systemEnabled || box.canSnooze(reminder.id, minutes: 5) {
            failures.append("延后未精确移除站内日程、重复执行或影响了系统计时")
        }
        return failures
    }
}
