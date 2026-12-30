import Combine
import Foundation
import EventKit

struct AgendaEvent: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool

    // Calendar intervals and EventKit all-day end dates are exclusive at midnight.
    func overlaps(_ interval: DateInterval) -> Bool {
        guard end >= start, start < interval.end else { return false }
        return end == start ? start >= interval.start : end > interval.start
    }

    static func ordered(_ events: [Self], in month: DateInterval) -> [Self] {
        events.filter { $0.overlaps(month) }.sorted {
            if $0.allDay != $1.allDay { return $0.allDay }
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end < $1.end }
            return $0.id < $1.id
        }
    }
}

protocol AgendaSource: Sendable {
    func authorize() async throws -> Bool
    func read(_ month: DateInterval) async throws -> [AgendaEvent]
}

enum AgendaFailure: Error { case denied, unavailable }

@MainActor
final class AgendaModel: ObservableObject {
    @Published private(set) var selectedDate: Date
    @Published private(set) var events: [AgendaEvent] = []
    @Published private(set) var connected = false
    @Published private(set) var isDemo = false
    @Published private(set) var isLoading = false
    @Published private(set) var status = ""

    private let makeSource: () -> any AgendaSource
    private let now: () -> Date
    private let zone: () -> TimeZone
    private let changes: NotificationCenter
    private var calendar: Calendar
    private var followsToday = true
    private var visible = false
    private var visibleMonths: [ObjectIdentifier: Date] = [:]
    private var source: (any AgendaSource)?
    private var query: Task<Void, Never>?
    private var epoch = 0
    private var clockObserver: AnyCancellable?
    private var storeObserver: AnyCancellable?

    init(source: @escaping () -> any AgendaSource = { EventKitAgenda() },
         now: @escaping () -> Date = Date.init, zone: @escaping () -> TimeZone = { .current },
         changes: NotificationCenter = .default) {
        makeSource = source
        self.now = now
        self.zone = zone
        self.changes = changes
        var local = Calendar(identifier: .gregorian)
        local.firstWeekday = 2
        local.timeZone = zone()
        calendar = local
        selectedDate = local.startOfDay(for: now())
    }

    func events(on day: Date) -> [AgendaEvent] {
        guard let interval = calendar.dateInterval(of: .day, for: day) else { return [] }
        return events.filter { $0.overlaps(interval) }
    }

    func events(in month: Date) -> [AgendaEvent] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        return events.filter { $0.overlaps(interval) }
    }

    /// Each display owns its selected date. One reader fetches only the distinct
    /// months in view, never the intervening months between two displays.
    func setVisibleMonth(_ date: Date?, for owner: ObjectIdentifier) {
        let previous = Set(visibleMonths.values)
        if let date, date.timeIntervalSinceReferenceDate.isFinite,
           let interval = calendar.dateInterval(of: .month, for: date) {
            visibleMonths[owner] = interval.start
        } else {
            visibleMonths.removeValue(forKey: owner)
        }
        guard previous != Set(visibleMonths.values) else { return }
        if !visibleMonths.isEmpty || isDemo { refresh() }
        else if connected { cancelQuery() }
    }

    func select(_ date: Date) {
        guard date.timeIntervalSinceReferenceDate.isFinite else { return }
        let day = calendar.startOfDay(for: date)
        let changedMonth = !calendar.isDate(day, equalTo: selectedDate, toGranularity: .month)
        followsToday = calendar.isDate(day, inSameDayAs: now())
        selectedDate = day
        if changedMonth { refresh() }
    }

    func moveMonth(_ delta: Int) {
        guard (-1200...1200).contains(delta), let target = calendar.date(byAdding: .month, value: delta, to: selectedDate)
        else { return }
        select(target)
    }

    func goToday() { select(now()) }

    func connect() {
        guard visible, !isDemo, !connected, !isLoading else { return }
        let reader = makeSource()
        source = reader
        isLoading = true
        status = "正在请求日历权限"
        let token = epoch
        query = Task { [weak self] in
            do {
                try Task.checkCancellation()
                guard try await reader.authorize() else { throw AgendaFailure.denied }
                guard let self, self.accepts(token) else { return }
                self.connected = true
                self.observeStore()
                self.refresh()
            } catch {
                guard let self, self.accepts(token) else { return }
                self.disconnect()
                self.status = (error as? AgendaFailure) == .denied ? Self.deniedMessage : "无法连接日历，请重试"
            }
        }
    }

    func refresh() {
        let dates = visibleMonths.isEmpty ? [selectedDate] : Array(Set(visibleMonths.values)).sorted()
        let months = dates.compactMap { calendar.dateInterval(of: .month, for: $0) }
        guard !months.isEmpty else { return }
        if isDemo {
            events = months.flatMap { demoEvents(in: $0) }
            status = "演示日程"
            return
        }
        guard visible, connected, let source else { return }
        cancelQuery()
        let token = epoch
        isLoading = true
        status = "正在读取日程"
        query = Task { [weak self] in
            do {
                var rows: [AgendaEvent] = []
                var seen = Set<AgendaEvent>()
                for month in months {
                    try Task.checkCancellation()
                    let records = try await source.read(month)
                    rows += records.filter { seen.insert($0).inserted }
                }
                guard let self, self.accepts(token) else { return }
                self.events = rows
                self.status = rows.isEmpty ? "本月暂无日程" : ""
            } catch AgendaFailure.denied {
                guard let self, self.accepts(token) else { return }
                self.disconnect()
                self.status = Self.deniedMessage
                return
            } catch {
                guard let self, self.accepts(token) else { return }
                self.status = "无法读取日程，请重试"
            }
            self?.isLoading = false
            self?.query = nil
        }
    }

    func setVisible(_ visible: Bool) {
        guard self.visible != visible else { return }
        self.visible = visible
        if !visible {
            clockObserver = nil
            if !isDemo { releaseSource() }
            return
        }
        clockObserver = Publishers.Merge(
            changes.publisher(for: .NSCalendarDayChanged), changes.publisher(for: .NSSystemTimeZoneDidChange)
        ).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateLocalDay() }
        if connected && !isDemo {
            source = makeSource()
            observeStore()
        }
        updateLocalDay()
    }

    func disconnect() {
        guard !isDemo else { return }
        releaseSource()
        connected = false
        status = ""
    }

    func setDemo(_ demo: Bool) {
        guard demo != isDemo else { return }
        releaseSource()
        isDemo = demo
        connected = false
        followsToday = true
        status = ""
        updateLocalDay()
    }

    func stop() {
        setVisible(false)
        visibleMonths.removeAll()
        setDemo(false)
        disconnect()
    }

    private static let deniedMessage = "请在系统设置中允许日历完全访问"

    private func accepts(_ token: Int) -> Bool {
        visible && !isDemo && epoch == token && !Task.isCancelled
    }

    private func cancelQuery() {
        epoch &+= 1
        query?.cancel()
        query = nil
        isLoading = false
        events = []
    }

    private func releaseSource() {
        cancelQuery()
        storeObserver = nil
        source = nil
        status = ""
    }

    private func observeStore() {
        storeObserver = changes.publisher(for: .EKEventStoreChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.visible, self.connected, !self.isDemo else { return }
                self.refresh()
            }
    }

    private func updateLocalDay() {
        let components = calendar.dateComponents([.year, .month, .day], from: selectedDate)
        let previous = calendar
        calendar.timeZone = zone()
        if previous.timeZone != calendar.timeZone {
            visibleMonths = visibleMonths.mapValues { day in
                calendar.date(from: previous.dateComponents([.year, .month], from: day)) ?? day
            }
        }
        selectedDate = calendar.startOfDay(for: followsToday ? now() : (calendar.date(from: components) ?? now()))
        refresh()
    }

    private func demoEvents(in month: DateInterval) -> [AgendaEvent] {
        let today = now()
        let anchor = month.start <= today && today < month.end ? today :
            (month.start <= selectedDate && selectedDate < month.end ? selectedDate : month.start)
        var rows: [AgendaEvent] = []
        func add(_ id: String, _ title: String, _ day: Date, _ hour: Int, _ minute: Int, _ duration: Int) {
            guard let start = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                  let end = calendar.date(byAdding: .minute, value: duration, to: start) else { return }
            rows.append(AgendaEvent(id: id, title: title, start: start, end: end, allDay: false))
        }
        add("sync", "晨间碰头会", anchor, 9, 30, 30)
        add("review", "设计方案评审", anchor, 14, 0, 60)
        add("walk", "傍晚散步", anchor, 18, 30, 45)
        for index in [2, 5, 10, 13, 17, 21, 24, 27] {
            guard let day = calendar.date(byAdding: .day, value: index, to: month.start),
                  !calendar.isDate(day, inSameDayAs: anchor),
                  let end = calendar.date(byAdding: .day, value: 1, to: day) else { continue }
            if index == 10 {
                rows.append(AgendaEvent(id: "day", title: "阅读日", start: day, end: end, allDay: true))
            } else {
                add("plan-\(index)", "整理下周计划", day, 10, 0, 45)
            }
        }
        return AgendaEvent.ordered(rows, in: month)
    }
}
