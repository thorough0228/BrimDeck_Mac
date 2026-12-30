import Foundation

@MainActor
enum PlannerChecks {
    private static let utc = TimeZone(secondsFromGMT: 0)!
    static func run() async throws {
        precondition(PlannerModel.selfTest().isEmpty)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
            calendar.date(from: .init(year: year, month: month, day: day, hour: hour))!
        }
        func day(_ d: Date) -> DateInterval { calendar.dateInterval(of: .day, for: d)! }

        let jan = date(2024, 1, 31, 9)
        let leap = date(2024, 2, 29, 9)
        var item = PlanEvent(title: "测试", start: jan, end: jan.addingTimeInterval(3600), recurrence: .monthly)
        precondition(item.occurrences(in: day(leap), calendar: calendar).first?.start == leap)
        precondition(item.occurrences(in: day(date(2024, 3, 31)), calendar: calendar).first?.start == date(2024, 3, 31, 9))
        precondition(item.occurrences(in: day(date(2025, 2, 28)), calendar: calendar).count == 1)
        for (month, last) in [(4, 30), (5, 31), (6, 30), (7, 31), (8, 31), (9, 30)] {
            let expected = date(2024, month, last, 9)
            precondition(item.occurrences(in: day(expected), calendar: calendar).first?.start == expected)
        }
        item = PlanEvent(title: "周年", start: leap, end: leap.addingTimeInterval(3600), recurrence: .yearly)
        precondition(item.occurrences(in: day(date(2025, 2, 28)), calendar: calendar).first?.start == date(2025, 2, 28, 9))
        precondition(item.occurrences(in: day(date(2028, 2, 29)), calendar: calendar).first?.start == date(2028, 2, 29, 9))
        item.recurrence = .weekdays
        precondition(item.occurrences(in: day(date(2024, 3, 2)), calendar: calendar).isEmpty)
        precondition(item.occurrences(in: day(date(2024, 3, 4)), calendar: calendar).count == 1)
        item.recurrence = .weekly
        precondition(item.occurrences(in: day(date(2024, 3, 7)), calendar: calendar).count == 1)
        precondition(item.occurrences(in: day(date(2024, 3, 6)), calendar: calendar).isEmpty)
        item.recurrence = .daily
        item.end = leap.addingTimeInterval(2 * 86400)
        precondition(item.occurrences(in: day(date(2061, 2, 15)), calendar: calendar).count == 3)
        var pacific = calendar
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let beforeDST = pacific.date(from: .init(year: 2024, month: 3, day: 9))!
        let dst = pacific.date(byAdding: .day, value: 1, to: beforeDST)!
        let recurring = PlanEvent(title: "全天", start: beforeDST, end: dst, allDay: true, recurrence: .daily)
        let dstDay = pacific.dateInterval(of: .day, for: dst)!
        let dstResult = recurring.occurrences(in: dstDay, calendar: pacific)
        precondition(dstDay.duration == 23 * 3600 && dstResult.count == 1 && dstResult[0].end == dstDay.end)
        print("PASS · weekly, weekday, anchored monthly, leap-year fallback and DST all-day recurrence")

        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("planner-check-\(UUID().uuidString)")
        let file = root.appendingPathComponent("Planner.json")
        defer { try? manager.removeItem(at: root) }
        var now = date(2024, 2, 29, 10)
        func planner() -> PlannerModel { PlannerModel(file: file, now: { now }, zone: { utc }) }
        let inbox = InboxModel(now: { now })
        let local = planner()
        local.start(inbox: inbox)
        precondition(!manager.fileExists(atPath: file.path) && local.deadline == nil)
        let all = PlanEvent(title: "跨月", start: date(2024, 2, 28), end: date(2024, 3, 2), allDay: true)
        precondition(local.save(all) == nil && local.events(on: date(2024, 3, 2)).isEmpty)
        precondition(local.markedDays(in: leap) == [28, 29] && local.markedDays(in: date(2024, 3, 1)) == [1])
        let cross = PlanEvent(title: "跨夜", start: date(2024, 2, 29, 23), end: date(2024, 3, 1, 1))
        precondition(local.save(cross) == nil && local.events(on: date(2024, 3, 1)).count == 2)
        precondition(local.remove(cross) == nil && local.remove(all) == nil)
        precondition(local.save(PlanEvent(title: "无效", start: now, end: now)) != nil)
        precondition(local.save(PlanTodo(title: "   ")) != nil)
        let todo = PlanTodo(title: "长期")
        precondition(local.save(todo) == nil && local.anytime.count == 1)
        var dated = todo
        dated.day = date(2024, 2, 27)
        precondition(local.save(dated) == nil && local.anytime.isEmpty && local.overdueDays(in: leap) == [27])
        precondition(local.toggle(dated) == nil && local.overdueDays(in: leap).isEmpty)
        precondition(local.toggle(dated) != nil)
        let complete = local.todos(on: dated.day!)[0]
        precondition(local.save(PlanEvent(title: "错误", start: now, end: now), replacing: complete) != nil)
        precondition(local.todos == [complete])
        precondition(local.save(cross, replacing: complete) == nil && local.todos.isEmpty && local.events == [cross])
        precondition(local.saveNote("一", on: leap) == nil && local.saveNote("二", on: now) == nil)
        let march = date(2024, 3, 1)
        precondition(local.note(on: leap) == "二" && local.note(on: march).isEmpty)
        precondition(local.saveNote("三月", on: march) == nil && local.note(on: leap) == "二")
        let bytes = try Data(contentsOf: file)
        inbox.setDemo(true)
        local.setDemo(true)
        local.saveNote("模拟", on: now)
        let noLeak = try Data(contentsOf: file)
        precondition(noLeak == bytes && local.note(on: now) == "模拟")
        inbox.setDemo(false)
        local.setDemo(false)
        precondition(local.note(on: now) == "二" && local.note(on: march) == "三月" && local.events == [cross])
        precondition(local.saveNote("", on: march) == nil && local.note(on: now) == "二")
        precondition(local.saveNote("", on: now) == nil && local.remove(cross) == nil)
        print("PASS · day boundaries, markers, overdue tasks, conversion rollback, single note and demo isolation")

        let start = now.addingTimeInterval(1800)
        let a = PlanEvent(title: "甲", start: start, end: start.addingTimeInterval(1800), reminderMinutes: 10)
        let b = PlanEvent(title: "乙", start: a.end, end: a.end.addingTimeInterval(600), reminderMinutes: 30)
        precondition(local.save(a) == nil && local.save(b) == nil && inbox.items.isEmpty)
        precondition(local.deadline == start.addingTimeInterval(-600))
        now = start.addingTimeInterval(-600)
        local.reconcile()
        precondition(local.summary?.contains("甲") == true && inbox.items.count == 1 && local.deadline == start)
        inbox.markRead(inbox.items[0].id)
        inbox.setDemo(true)
        local.setDemo(true)
        precondition(!inbox.items.contains(where: { $0.planDate == a.start }))
        now = start
        inbox.setDemo(false)
        local.setDemo(false)
        precondition(inbox.unreadCount == 1 && inbox.items.first(where: { $0.planDate == a.start })?.isRead == true)
        precondition(local.deadline == a.end)
        local.reconcile()
        precondition(inbox.items.count == 2 && inbox.items.allSatisfy { !$0.isSession && $0.planDate != nil })
        precondition(local.summary?.contains("甲") == true && local.summary?.contains("进行中") == true)
        local.reconcile()
        inbox.markRead(inbox.items[1].id)
        local.reconcile()
        precondition(inbox.unreadCount == 1 && inbox.items.count == 2)
        local.stop()
        precondition(local.deadline == nil && local.events.isEmpty && inbox.items.isEmpty)
        let restored = planner()
        now = a.end
        restored.start(inbox: inbox)
        precondition(inbox.items.count == 1 && inbox.items.first?.planDate == b.start)
        precondition(restored.summary?.contains("乙") == true)
        precondition(restored.remove(b) == nil && inbox.items.isEmpty)
        let repeated = PlanEvent(title: "连续", start: now, end: now.addingTimeInterval(3600), recurrence: .daily,
                                 reminderMinutes: 2 * 1440)
        precondition(restored.save(repeated) == nil && inbox.items.count == 3)
        now.addTimeInterval(3 * 86400)
        restored.reconcile()
        precondition(inbox.items.count == 3 && inbox.items.allSatisfy { $0.planDate! >= now })
        inbox.clearRead()
        inbox.remove(inbox.items[0].id)
        restored.reconcile()
        precondition(inbox.items.count == 2 && restored.remove(repeated) == nil && inbox.items.isEmpty)
        print("PASS · active and upcoming deadlines, demo handoff, retained read state, wake catch-up, reminder overlap, jump date, cleanup and restart")

        let stale = planner()
        stale.start(inbox: InboxModel())
        precondition(restored.saveNote("当前", on: now) == nil)
        precondition(stale.saveNote("旧值", on: now) != nil && stale.note(on: now).isEmpty)
        let check = planner()
        check.start(inbox: InboxModel())
        precondition(check.note(on: now) == "当前")
        let broken = Data("bad".utf8)
        try broken.write(to: file)
        precondition(check.saveNote("不可覆盖", on: now) != nil && check.note(on: now) == "当前")
        let damaged = planner()
        damaged.start(inbox: InboxModel())
        precondition(!damaged.status.isEmpty && damaged.save(todo) != nil)
        let disk = try Data(contentsOf: file)
        precondition(disk == broken)
        for model in [restored, stale, check, damaged] { model.stop() }
        print("PASS · optimistic concurrency and corrupt-file protection")
    }
}
