import Foundation

enum PlanRepeat: String, Codable, CaseIterable {
    case none, daily, weekdays, weekly, monthly, yearly

    var title: String {
        switch self {
        case .none: "不重复"
        case .daily: "每天"
        case .weekdays: "工作日"
        case .weekly: "每周"
        case .monthly: "每月"
        case .yearly: "每年"
        }
    }
}

struct PlanTodo: Identifiable, Equatable, Codable {
    let id: UUID
    var title: String
    var day: Date?
    var done: Bool

    init(id: UUID = UUID(), title: String, day: Date? = nil, done: Bool = false) {
        self.id = id
        self.title = title
        self.day = day
        self.done = done
    }
}

struct PlanOccurrence: Identifiable, Equatable {
    let event: PlanEvent
    let start: Date
    let end: Date
    var id: String { "plan-\(event.id.uuidString)-\(start.timeIntervalSinceReferenceDate.bitPattern)" }
    var reminder: Date? {
        event.reminderMinutes.map { start.addingTimeInterval(-Double($0) * 60) }
    }
}

struct PlanEvent: Identifiable, Equatable, Codable {
    let id: UUID
    var title: String
    var body: String
    var start: Date
    /// Exclusive for both all-day and timed events.
    var end: Date
    var allDay: Bool
    var recurrence: PlanRepeat
    var reminderMinutes: Int?

    init(id: UUID = UUID(), title: String, body: String = "", start: Date, end: Date, allDay: Bool = false,
         recurrence: PlanRepeat = .none, reminderMinutes: Int? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.start = start
        self.end = end
        self.allDay = allDay
        self.recurrence = recurrence
        self.reminderMinutes = reminderMinutes
    }

    /// Recalculate every instance from the original anchor (31 Jan → 28 Feb → 31 Mar).
    /// Seek to just before the requested period so long-running series do not replay years of history.
    func occurrences(in period: DateInterval, calendar: Calendar, includeNext: Bool = false) -> [PlanOccurrence] {
        guard end > start else { return [] }
        if recurrence == .none {
            guard end > period.start && (includeNext || start < period.end) else { return [] }
            return [PlanOccurrence(event: self, start: start, end: end)]
        }
        let step: Calendar.Component
        switch recurrence {
        case .monthly: step = .month
        case .yearly: step = .year
        case .weekly: step = .weekOfYear
        default: step = .day
        }
        let duration = end.timeIntervalSince(start)
        let allDays = calendar.dateComponents([.day], from: start, to: end).day ?? 1
        let earliest = period.start.addingTimeInterval(-duration)
        var index = max(0, (calendar.dateComponents([step], from: start, to: earliest).value(for: step) ?? 0) - 2)
        var rows: [PlanOccurrence] = []
        while let date = calendar.date(byAdding: step, value: index, to: start) {
            index += 1
            if date >= period.end && !includeNext { break }
            if recurrence == .weekdays && [1, 7].contains(calendar.component(.weekday, from: date)) { continue }
            let finish = allDay ? calendar.date(byAdding: .day, value: allDays, to: date) : date.addingTimeInterval(duration)
            guard let finish, finish > period.start else { continue }
            rows.append(PlanOccurrence(event: self, start: date, end: finish))
            if date >= period.end { break }
        }
        return rows
    }
}
