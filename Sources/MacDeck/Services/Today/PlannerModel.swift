import AppKit
import Combine

struct PlannerSummaryTarget: Equatable {
    enum Kind { case events, todos, note }
    let day: Date
    let kind: Kind
}

@MainActor
final class PlannerModel: ObservableObject {
    @Published private(set) var isDemo = false
    @Published private(set) var status = ""
    @Published private(set) var summary: String?
    @Published private(set) var summaryTarget: PlannerSummaryTarget?
    @Published private var book: PlanBook
    var events: [PlanEvent] { book.events }
    var todos: [PlanTodo] { book.todos }
    var anytime: [PlanTodo] { ordered(todos.filter { $0.day == nil }) }
    private(set) var deadline: Date?

    private var calendar: Calendar
    private let now: () -> Date
    private let zone: () -> TimeZone
    private let overrideFile: URL?
    private var store: PlanRepository?
    private weak var inbox: InboxModel?
    private var started = false
    private var alarm: Task<Void, Never>?
    private var observedDay: String?
    private var observers: [AnyCancellable] = []

    /// Construction, non-started previews and demo never access the user's file.
    init(file: URL? = nil, now: @escaping () -> Date = Date.init, zone: @escaping () -> TimeZone = { .current }) {
        self.overrideFile = file
        self.now = now
        self.zone = zone
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.firstWeekday = 2
        gregorian.timeZone = zone()
        calendar = gregorian
        book = PlanBook(calendar: gregorian)
    }

    deinit { alarm?.cancel() }

    func start(inbox: InboxModel, demo: Bool = false) {
        self.inbox = inbox
        inbox.onSnooze = { [weak self] in self?.reconcile() }
        guard !started else { setDemo(demo); return }
        started = true
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observe(.default, name)
        }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
        switchSource(demo: demo)
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        observers.append(center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
            // A wall clock change also shifts the relative wait for an unchanged date.
            self?.alarm?.cancel()
            self?.alarm = nil
            self?.deadline = nil
            self?.reconcile()
        })
    }

    func setDemo(_ demo: Bool) {
        guard demo != isDemo else { return }
        switchSource(demo: demo)
    }

    func stop() {
        started = false
        alarm?.cancel()
        alarm = nil
        deadline = nil
        observers.removeAll()
        observedDay = nil
        inbox?.syncPlanAlerts([], demo: isDemo)
        inbox?.onSnooze = nil
        inbox = nil
        store = nil
        book = PlanBook(calendar: calendar)
        isDemo = false
        summary = nil
        summaryTarget = nil
        status = ""
    }

    private func switchSource(demo: Bool) {
        alarm?.cancel()
        alarm = nil
        deadline = nil
        isDemo = demo
        status = ""
        summary = nil
        summaryTarget = nil
        calendar.timeZone = zone()
        store = nil
        var next = PlanBook(calendar: calendar)
        if demo {
            next = sample()
        } else if started {
            let path = overrideFile ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first?.appendingPathComponent("MacDeck/Planner.json")
            do {
                guard let path, path.isFileURL else { throw PlannerFailure.unreadable }
                var repo = PlanRepository(file: path)
                next = try repo.load(calendar: calendar)
                store = repo
            } catch { status = PlannerFailure.unreadable.rawValue }
        }
        book = next
        reconcile()
    }

    private func sample() -> PlanBook {
        var sample = PlanBook(calendar: calendar)
        let instant = now()
        let today = calendar.startOfDay(for: instant)
        let base = instant.addingTimeInterval(-900)
        let later = calendar.date(byAdding: .day, value: 1, to: today)!
        sample.events = [
            PlanEvent(title: "产品设计评审", body: "确认本周交互细节与发布安排", start: base, end: instant.addingTimeInterval(1800),
                      reminderMinutes: 10),
            PlanEvent(title: "整理工作周报", start: instant.addingTimeInterval(3600), end: instant.addingTimeInterval(5400)),
            PlanEvent(title: "团队同步", start: later.addingTimeInterval(36000), end: later.addingTimeInterval(37800), recurrence: .weekly)
        ]
        sample.todos = [
            PlanTodo(title: "补充会议纪要", day: today),
            PlanTodo(title: "确认新版文案", day: today, done: true),
            PlanTodo(title: "整理灵感清单"),
            PlanTodo(title: "回顾上周进展", day: calendar.date(byAdding: .day, value: -2, to: today))
        ]
        sample.notes[PlanBook.key(today, calendar)] = "今天先完成设计评审，再检查发布清单。"
        return sample
    }

    func events(on day: Date) -> [PlanOccurrence] {
        guard let interval = calendar.dateInterval(of: .day, for: day) else { return [] }
        return events.flatMap { $0.occurrences(in: interval, calendar: calendar) }.sorted {
            if $0.event.allDay != $1.event.allDay { return $0.event.allDay }
            return $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start
        }
    }

    func todos(on day: Date) -> [PlanTodo] {
        ordered(todos.filter { $0.day.map { calendar.isDate($0, inSameDayAs: day) } == true })
    }

    private func ordered(_ list: [PlanTodo]) -> [PlanTodo] {
        list.filter { !$0.done } + list.filter(\.done)
    }

    func note(on day: Date) -> String {
        book.notes[PlanBook.key(day, calendar)] ?? ""
    }

    func markedDays(in month: Date) -> Set<Int> {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        var days = Set<Int>()
        for event in events {
            for item in event.occurrences(in: interval, calendar: calendar) {
                let first = calendar.component(.day, from: max(item.start, interval.start))
                let last = calendar.component(.day, from: min(item.end, interval.end).addingTimeInterval(-0.001))
                if first <= last { days.formUnion(first...last) }
            }
        }
        for day in todos.compactMap(\.day) where day >= interval.start && day < interval.end {
            days.insert(calendar.component(.day, from: day))
        }
        if !book.notes.isEmpty, let range = calendar.range(of: .day, in: .month, for: month) {
            let base = PlanBook.key(month, calendar).prefix(8)
            for day in range where book.notes[String(base) + String(format: "%02d", day)] != nil { days.insert(day) }
        }
        return days
    }

    func overdueDays(in month: Date) -> Set<Int> {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        let today = calendar.startOfDay(for: now())
        return Set(todos.compactMap { item -> Int? in
            guard !item.done, let day = item.day, day >= interval.start, day < min(today, interval.end) else { return nil }
            return calendar.component(.day, from: day)
        })
    }

    /// Commit first. A failed disk operation leaves both the visible data and the original file intact.
    private func commit(_ next: PlanBook) -> String? {
        if !isDemo {
            guard started, store != nil else { return status.isEmpty ? "计划尚未就绪" : status }
            do { try store?.commit(next) }
            catch {
                status = (error as? PlannerFailure ?? .write).rawValue
                return status
            }
        }
        status = ""
        book = next
        reconcile()
        return nil
    }

    @discardableResult func save(_ event: PlanEvent) -> String? { put(event, replacing: nil) }

    @discardableResult func save(_ event: PlanEvent, replacing todo: PlanTodo) -> String? {
        put(event, replacing: todo)
    }

    private func put(_ value: PlanEvent, replacing todo: PlanTodo?) -> String? {
        var event = value
        event.title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PlanBook.validDate(event.start), PlanBook.validDate(event.end) else { return "日期无效" }
        if event.allDay {
            event.start = calendar.startOfDay(for: event.start)
            event.end = calendar.startOfDay(for: event.end)
        }
        if let issue = PlanBook.issue(event, calendar: calendar) { return issue }
        var next = book
        if let todo {
            guard let index = next.todos.firstIndex(of: todo), !next.events.contains(where: { $0.id == event.id })
            else { return "待办已更改，请重新打开" }
            next.todos.remove(at: index)
        }
        if let i = next.events.firstIndex(where: { $0.id == event.id }) { next.events[i] = event }
        else { next.events.append(event) }
        return commit(next)
    }

    @discardableResult func save(_ value: PlanTodo) -> String? {
        var item = value
        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PlanBook.validTitle(item.title) else { return "标题须为 1 至 120 个字符" }
        if let day = item.day {
            guard PlanBook.validDate(day) else { return "日期无效" }
            item.day = calendar.startOfDay(for: day)
        }
        var next = book
        if let i = next.todos.firstIndex(where: { $0.id == item.id }) { next.todos[i] = item }
        else { next.todos.append(item) }
        return commit(next)
    }

    @discardableResult func toggle(_ todo: PlanTodo) -> String? {
        guard let index = todos.firstIndex(of: todo) else { return "待办已更改，请刷新" }
        var next = book
        next.todos[index].done.toggle()
        return commit(next)
    }

    @discardableResult func remove(_ todo: PlanTodo) -> String? {
        guard let index = todos.firstIndex(of: todo) else { return "待办已更改，请刷新" }
        var next = book
        next.todos.remove(at: index)
        return commit(next)
    }

    @discardableResult func remove(_ event: PlanEvent) -> String? {
        guard let index = events.firstIndex(of: event) else { return "日程已更改，请刷新" }
        var next = book
        next.events.remove(at: index)
        return commit(next)
    }

    @discardableResult func saveNote(_ text: String, on date: Date) -> String? {
        guard PlanBook.validDate(date), text.count <= 8000 else { return "便签最多 8000 字" }
        var next = book
        next.notes[PlanBook.key(date, calendar)] = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        return commit(next)
    }
}

extension PlannerModel {
    /// Recompute from the current wall clock after waking, rather than replaying missed timer ticks.
    func reconcile() {
        guard started || isDemo else { return }
        let instant = now()
        if calendar.timeZone != zone() {
            calendar.timeZone = zone()
            var adjusted = book
            adjusted.adjust(to: calendar)
            book = adjusted
        }
        let day = PlanBook.key(instant, calendar)
        if observedDay != nil && observedDay != day { objectWillChange.send() }
        observedDay = day
        let tomorrow = calendar.dateInterval(of: .day, for: instant)!.end
        var waking: Date?
        func schedule(_ date: Date) {
            guard date > instant else { return }
            waking = min(waking ?? date, date)
        }
        var current: PlanOccurrence?
        var upcoming: PlanOccurrence?
        var reminders: [InboxItem] = []
        for item in events {
            // Include every active occurrence, every occurrence whose lead time has already
            // begun (possibly several for one series), plus one future start for the next alarm.
            let lead = Double(item.reminderMinutes ?? 0) * 60
            let range = DateInterval(start: instant, end: max(tomorrow, instant.addingTimeInterval(lead + 1)))
            let slots = item.occurrences(in: range, calendar: calendar, includeNext: true)
            for (index, slot) in slots.enumerated() {
                schedule(slot.start)
                schedule(slot.end)
                if slot.start <= instant {
                    if current == nil || (current!.event.allDay && !item.allDay)
                        || (item.allDay == current!.event.allDay && slot.end < current!.end) { current = slot }
                } else {
                    if slot.start < tomorrow || slot.start.timeIntervalSince(instant) <= 3600 {
                        if upcoming == nil || slot.start < upcoming!.start { upcoming = slot }
                    } else {
                        schedule(slot.start.addingTimeInterval(-3600))
                    }
                }
                if let due = slot.reminder {
                    schedule(due)
                    if due <= instant {
                        let detail = slot.start <= instant ? "日程进行中" : "即将开始"
                        let label = item.allDay ? "全天" : clockLabel(slot.start)
                        let day = calendar.dateComponents([.month, .day], from: slot.start)
                        let nextDue = index + 1 < slots.count ? slots[index + 1].reminder : nil
                        reminders.append(InboxItem(id: slot.id, title: String(item.title.prefix(48)),
                            detail: "\(detail) · \(day.month!)/\(day.day!) \(label)",
                            date: due, isRead: false, isSession: false, planDate: slot.start,
                            snoozeBefore: min(slot.end, nextDue ?? slot.end), planDue: due))
                    }
                }
            }
        }
        let text: String?
        let target: PlannerSummaryTarget?
        let today = calendar.startOfDay(for: instant)
        if let current {
            text = "进行中 · " + String(current.event.title.prefix(16))
            target = .init(day: today, kind: .events)
        } else if let upcoming {
            let label = upcoming.event.allDay ? "全天" : clockLabel(upcoming.start)
            text = label + " · " + String(upcoming.event.title.prefix(16))
            target = .init(day: calendar.startOfDay(for: upcoming.start), kind: .events)
        } else if let todo = todos(on: instant).first(where: { !$0.done }) {
            text = "待办 · " + String(todo.title.prefix(16))
            target = .init(day: today, kind: .todos)
        } else if !note(on: instant).isEmpty {
            text = "今日便签"
            target = .init(day: today, kind: .note)
        } else { text = nil; target = nil }
        if summaryTarget != target { summaryTarget = target }
        if summary != text { summary = text }
        if let snooze = inbox?.syncPlanAlerts(reminders, demo: isDemo) { schedule(snooze) }
        if text != nil || !book.notes.isEmpty || !todos.isEmpty || waking != nil { schedule(tomorrow) }
        arm(waking)
    }

    private func clockLabel(_ date: Date) -> String {
        String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }

    private func arm(_ date: Date?) {
        guard started, date != deadline else { return }
        alarm?.cancel()
        alarm = nil
        deadline = date
        guard let date else { return }
        let delay = max(0.03, date.timeIntervalSince(now()))
        alarm = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), clock: .continuous) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.deadline = nil
            self.alarm = nil
            self.reconcile()
        }
    }

    static func selfTest() -> [String] {
        let stamp = Date(timeIntervalSince1970: 1_800_000_000)
        let model = PlannerModel(now: { stamp })
        model.setDemo(true)
        defer { model.stop() }
        let note = "演示便签"
        guard model.summary != nil, model.saveNote(note, on: stamp) == nil, model.note(on: stamp) == note,
              let item = model.anytime.first, model.toggle(item) == nil,
              model.anytime.contains(where: { $0.id == item.id && $0.done })
        else { return ["计划编辑或摘要异常"] }
        model.setDemo(false)
        guard model.todos.isEmpty, model.events.isEmpty, model.note(on: stamp).isEmpty, model.summary == nil
        else { return ["计划演示内容未隔离"] }
        return []
    }
}
