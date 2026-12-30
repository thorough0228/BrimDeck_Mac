import SwiftUI

enum AgendaDisplay {
    static var calendar: Calendar {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = .current
        local.firstWeekday = 2
        return local
    }
    static let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    static func month(_ selection: Date, calendar: Calendar) -> [Date] {
        guard let first = calendar.dateInterval(of: .month, for: selection)?.start else { return [] }
        let offset = (calendar.component(.weekday, from: first) + 5) % 7
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0 - offset, to: first) }
    }

    /// Mark each event's first and past-the-last dates once. The prefix sum
    /// also handles all-day spans, exclusive midnight ends and local DST.
    static func index(_ events: [AgendaEvent], days: [Date], selection: Date, calendar: Calendar)
        -> (marks: [Bool], selected: [AgendaEvent]) {
        guard let last = days.last, let gridEnd = calendar.dateInterval(of: .day, for: last)?.end,
              let interval = calendar.dateInterval(of: .day, for: selection) else {
            return (Array(repeating: false, count: days.count), [])
        }
        func boundary(_ date: Date, inclusive: Bool) -> Int {
            var lower = 0, upper = days.count
            while lower < upper {
                let mid = (lower + upper) / 2
                if days[mid] < date || (inclusive && days[mid] == date) { lower = mid + 1 }
                else { upper = mid }
            }
            return lower
        }
        var selected: [AgendaEvent] = []
        var changes = [Int](repeating: 0, count: days.count + 1)
        for event in events where event.end >= event.start && event.start < gridEnd {
            if event.overlaps(interval) { selected.append(event) }
            let first = max(0, boundary(event.start, inclusive: true) - 1)
            let end = boundary(event.end, inclusive: event.start == event.end)
            guard first < end else { continue }
            changes[first] += 1
            changes[end] -= 1
        }
        var active = 0
        let marks = days.indices.map { i in
            active += changes[i]
            return active > 0
        }
        return (marks, selected)
    }

    static func time(_ event: AgendaEvent, on day: Date, calendar: Calendar) -> String {
        guard let bounds = calendar.dateInterval(of: .day, for: day) else { return "—" }
        let earlier = event.start < bounds.start
        let later = event.end > bounds.end
        if event.allDay { return earlier || later ? "全天 · 跨日" : "全天" }
        if event.start == event.end { return DeckClock.time(event.start) }
        let start = earlier ? "跨日延续" : DeckClock.time(event.start)
        let end = later ? "延续至次日" : event.end == bounds.end ? "24:00" : DeckClock.time(event.end)
        return start + " – " + end
    }
}

struct PlannerCalendar: View {
    @ObservedObject var planner: PlannerModel
    @ObservedObject var agenda: AgendaModel
    @ObservedObject var state: DeckState
    @State var yearPicker: Int? = nil

    private var date: Date { state.plannerDate }
    private var calendar: Calendar { AgendaDisplay.calendar }

    var body: some View {
        let parts = calendar.dateComponents([.year, .month], from: date)
        let year = parts.year ?? 2000
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Button { yearPicker = yearPicker == nil ? year : nil } label: {
                    HStack(spacing: 4) {
                        Text("\(String(year)) 年 \(parts.month ?? 1) 月")
                        Image(systemName: yearPicker == nil ? "chevron.down" : "chevron.up")
                            .font(.system(size: 9, weight: .bold))
                    }.font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white).padding(.horizontal, 4).frame(height: 28)
                }.buttonStyle(DeckButtonStyle()).accessibilityHint("跳转到其他年月")
                Spacer(minLength: 0)
                if !calendar.isDateInToday(date) || yearPicker != nil {
                    Button {
                        state.plannerDate = calendar.startOfDay(for: Date())
                        yearPicker = nil
                    } label: {
                        Text("今天").font(.system(size: 11)).frame(width: 32, height: 24)
                    }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
                }
                GlyphButton(icon: "chevron.left", title: "上个月") { navigate(-1) }
                GlyphButton(icon: "chevron.right", title: "下个月") { navigate(1) }
            }.frame(height: 30)
            Rectangle().fill(Ink.rule).frame(height: 1)
            if let yearPicker {
                monthPicker(yearPicker, current: parts)
            } else {
                monthGrid
            }
        }
        .padding(.horizontal, 8).frame(width: 222, height: 278).card(tint: Ink.mint)
        .onChange(of: date) { _, _ in yearPicker = nil }
    }

    private var monthGrid: some View {
        let days = AgendaDisplay.month(date, calendar: calendar)
        let system = AgendaDisplay.index(agenda.events(in: date), days: days, selection: date, calendar: calendar)
        let marked = planner.markedDays(in: date)
        let overdue = planner.overdueDays(in: date)
        return VStack(spacing: 7) {
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                GridRow {
                    ForEach(0..<7, id: \.self) { i in
                        Text(AgendaDisplay.weekdays[i]).font(.system(size: 11, weight: .medium))
                            .foregroundStyle(i >= 5 ? Ink.apricot : Ink.muted).frame(height: 18)
                    }
                }
                ForEach(0..<(days.count / 7), id: \.self) { row in
                    GridRow {
                        ForEach(0..<7, id: \.self) { col in
                            let i = row * 7 + col
                            let day = days[i]
                            let number = calendar.component(.day, from: day)
                            dateButton(day, number: number, occupied: marked.contains(number),
                                       overdue: overdue.contains(number), system: system.marks[i])
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                key("计划", tint: Ink.mint)
                key("逾期", tint: Ink.amber, hollow: true)
                key("日历", tint: Ink.blue)
            }.font(.system(size: 10.5)).foregroundStyle(Ink.muted).frame(height: 19)
        }.frame(height: 216)
    }

    private func key(_ title: String, tint: Color, hollow: Bool = false) -> some View {
        HStack(spacing: 4) {
            Circle().fill(hollow ? .clear : tint).overlay(Circle().strokeBorder(tint))
                .frame(width: 5, height: 5)
            Text(title)
        }
    }

    private func dateButton(_ day: Date, number: Int, occupied: Bool, overdue: Bool, system: Bool) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: date)
        let current = calendar.isDate(day, equalTo: date, toGranularity: .month)
        let today = calendar.isDateInToday(day)
        let label = "\(calendar.component(.month, from: day)) 月 \(number) 日" + (today ? "，今天" : "")
        let hint = (current && occupied ? "，有计划" : "") + (current && overdue ? "，有逾期待办" : "") +
            (system ? "，有只读日历" : "")
        return Button { state.plannerDate = day } label: {
            Text("\(number)").font(.system(size: 12, weight: today || selected ? .bold : .medium))
                .monospacedDigit().padding(.bottom, 2)
                .foregroundStyle(selected ? Ink.backdrop : today ? Ink.mint : current ? .white : Ink.muted.opacity(0.5))
                .frame(width: 27, height: 26)
                .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Ink.mint : .clear))
                .overlay(alignment: .bottom) {
                    HStack(spacing: 2) {
                        if current && occupied {
                            Circle().fill(selected ? Ink.backdrop : Ink.mint).frame(width: 3.5, height: 3.5)
                        }
                        if current && overdue {
                            Circle().strokeBorder(selected ? Ink.backdrop : Ink.amber, lineWidth: 1)
                                .frame(width: 5, height: 5)
                        }
                        if current && system {
                            Circle().fill(selected ? Color.indigo : Ink.blue).frame(width: 3.5, height: 3.5)
                        }
                    }.padding(.bottom, 2)
                }
        }
        .buttonStyle(DeckButtonStyle(tint: Ink.mint))
        .accessibilityLabel(label + hint)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func monthPicker(_ year: Int, current: DateComponents) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 2) {
                yearArrow(-10)
                yearArrow(-1)
                Text("\(String(year)) 年").font(.system(size: 14, weight: .semibold)).frame(width: 76)
                yearArrow(1)
                yearArrow(10)
            }
            Grid(horizontalSpacing: 5, verticalSpacing: 6) {
                ForEach(0..<4, id: \.self) { row in
                    GridRow {
                        ForEach(1...3, id: \.self) { col in
                            let month = row * 3 + col
                            Button {
                                if let next = calendar.date(from: DateComponents(year: year, month: month, day: 1)) {
                                    state.plannerDate = next
                                    yearPicker = nil
                                }
                            } label: {
                                Text("\(month) 月").frame(width: 60, height: 34)
                            }.buttonStyle(DeckButtonStyle(tint: Ink.mint,
                                active: current.month == month && current.year == year))
                        }
                    }
                }
            }
        }.frame(height: 216)
    }

    private func yearArrow(_ step: Int) -> some View {
        let symbol = "chevron." + (step < 0 ? "left" : "right") + (abs(step) == 10 ? ".2" : "")
        return GlyphButton(icon: symbol, title: (step < 0 ? "向前" : "向后") + "\(abs(step)) 年") {
            yearPicker = min(2100, max(1900, (yearPicker ?? 2000) + step))
        }
    }

    private func navigate(_ months: Int) {
        yearPicker = nil
        if let next = calendar.date(byAdding: .month, value: months, to: date), PlanBook.validDate(next) {
            state.plannerDate = next
        }
    }
}
