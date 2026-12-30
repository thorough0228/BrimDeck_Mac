import Foundation
import UserNotifications

extension AgendaModel {
    static func selfTest() -> [String] {
        var failures: [String] = []
        func check(_ ok: Bool, _ message: String) { if !ok { failures.append(message) } }
        guard let zone = TimeZone(identifier: "America/Los_Angeles") else { return ["缺少合成日历时区"] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        func date(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2024, month: month, day: day, hour: hour))!
        }
        let month = calendar.dateInterval(of: .month, for: date(2, 29))!
        func event(_ id: String, _ start: Date, _ end: Date, allDay: Bool = false) -> AgendaEvent {
            AgendaEvent(id: id, title: "测试", start: start, end: end, allDay: allDay)
        }
        let records = [
            event("before", date(1, 31), date(2, 1)), event("after", date(3, 1), date(3, 2)),
            event("over", date(1, 31, 23), date(2, 1, 1)), event("day", date(2, 28), date(3, 1), allDay: true),
            event("point", date(2, 1), date(2, 1)), event("invalid", date(2, 3), date(2, 2)),
            event("next", date(2, 29, 23), date(3, 1, 1))
        ]
        let rows = AgendaEvent.ordered(records, in: month)
        check(rows.map(\.id) == ["day", "over", "point", "next"], "月初月末排他边界、跨月及排序")
        check(records[3].overlaps(calendar.dateInterval(of: .day, for: date(2, 29))!)
              && !records[3].overlaps(calendar.dateInterval(of: .day, for: date(3, 1))!), "闰年全天结束日")
        for (m, d, hours) in [(3, 10, 23), (11, 3, 25)] {
            let day = calendar.dateInterval(of: .day, for: date(m, d))!
            check(day.duration == Double(hours * 3600) && day.end == date(m, d + 1) &&
                  event("span", date(m, d - 1, 23), date(m, d, 1)).overlaps(day) &&
                  !event("end", date(m, d - 1), day.start).overlaps(day) &&
                  !event("start", day.end, day.end).overlaps(day), "夏令时日期分界")
        }
        let model = AgendaModel(source: { preconditionFailure("Synthetic calendar requested a source") },
                                now: { date(1, 31, 12) }, zone: { zone }, changes: NotificationCenter())
        model.setVisible(true)
        model.moveMonth(1)
        check(model.selectedDate == date(2, 29) && !model.connected && !model.isLoading && model.events.isEmpty,
              "未连接月历翻月或月末截断")
        model.setDemo(true)
        model.connect()
        model.refresh()
        check(!model.events(on: date(1, 31)).isEmpty && model.isDemo && !model.isLoading, "合成日程")
        model.select(date(2, 29, 12))
        check(model.selectedDate == date(2, 29) && model.events.allSatisfy { $0.overlaps(month) }, "演示切月")
        model.goToday()
        check(model.selectedDate == date(1, 31), "回到今天")
        let a = NSObject(), b = NSObject()
        model.setVisibleMonth(date(2, 4), for: ObjectIdentifier(a))
        model.setVisibleMonth(date(6, 5), for: ObjectIdentifier(b))
        check(!model.events(in: date(2, 15)).isEmpty && !model.events(in: date(6, 2)).isEmpty &&
              model.events(in: date(3, 2)).isEmpty && model.events(in: date(1, 31)).isEmpty, "多屏按月读取")
        let count = model.events(in: date(2, 4)).count
        model.setVisibleMonth(date(2, 29), for: ObjectIdentifier(b))
        model.setVisibleMonth(nil, for: ObjectIdentifier(a))
        check(count > 0 && model.events.count == count && model.events(in: date(6, 5)).isEmpty, "多屏同月去重")
        model.setVisibleMonth(nil, for: ObjectIdentifier(b))
        model.stop()
        check(!model.isDemo && !model.connected && model.events.isEmpty, "日历停止清理")

        let own = "app.macdeck.today.synthetic"
        check(SystemAlerts.opensInbox(identifier: own, action: UNNotificationDefaultActionIdentifier) &&
              !SystemAlerts.opensInbox(identifier: own, action: UNNotificationDismissActionIdentifier) &&
              !SystemAlerts.opensInbox(identifier: "other", action: UNNotificationDefaultActionIdentifier) &&
              !SystemAlerts.opensInbox(identifier: own, action: "custom"), "定时提醒默认点击筛选")
        return failures
    }
}
