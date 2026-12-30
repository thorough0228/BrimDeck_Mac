import SwiftUI

struct AgendaControls: View {
    @ObservedObject var agenda: AgendaModel
    @ObservedObject var state: DeckState

    var body: some View {
        TransferButton(title: "今天", icon: "calendar") { agenda.goToday() }
        if agenda.connected || agenda.isDemo {
            GlyphButton(icon: "arrow.clockwise", title: "刷新日历") { agenda.refresh() }
                .disabled(agenda.isLoading)
            if !agenda.isDemo {
                TransferButton(title: "断开日历", icon: "xmark.circle") { agenda.disconnect() }
                    .help("停止访问并清除日程。系统权限可在系统设置中撤销")
            }
        } else {
            TransferButton(title: agenda.isLoading ? "连接中…" : "连接日历", icon: "calendar.badge.plus", tint: Ink.mint) {
                state.pinned = true
                agenda.connect()
            }.disabled(agenda.isLoading)
        }
    }
}

struct AgendaStatus: View {
    @ObservedObject var agenda: AgendaModel
    var body: some View {
        let fallback = agenda.connected ? "已连接系统日历 · 只读" : "连接后只读取日程，不修改日历"
        let text = agenda.isDemo ? "演示日程 · 未访问系统日历" : agenda.status.isEmpty ? fallback : agenda.status
        Label(text, systemImage: agenda.isLoading ? "hourglass" : "lock")
            .help(text).minimumScaleFactor(0.85)
    }
}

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

struct AgendaPage: View {
    @ObservedObject var agenda: AgendaModel

    var body: some View {
        let cal = AgendaDisplay.calendar
        let selection = agenda.selectedDate
        let parts = cal.dateComponents([.year, .month, .day, .weekday], from: selection)
        let days = AgendaDisplay.month(selection, calendar: cal)
        let index = AgendaDisplay.index(agenda.events, days: days, selection: selection, calendar: cal)
        return HStack(spacing: 12) {
            VStack(spacing: 3) {
                HStack(spacing: 2) {
                    Text("\(String(parts.year ?? 0)) 年 \(parts.month ?? 0) 月")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    GlyphButton(icon: "chevron.left", title: "上个月") { agenda.moveMonth(-1) }
                    GlyphButton(icon: "chevron.right", title: "下个月") { agenda.moveMonth(1) }
                }.padding(.leading, 14).padding(.trailing, 6).frame(height: 28)
                Grid(horizontalSpacing: 3, verticalSpacing: 1) {
                    GridRow {
                        ForEach(0..<7, id: \.self) { i in
                            Text(AgendaDisplay.weekdays[i]).font(.system(size: 11, weight: .medium))
                                .foregroundStyle(i >= 5 ? Ink.apricot : Ink.muted).frame(height: 19)
                        }
                    }
                    ForEach(0..<(days.count / 7), id: \.self) { row in
                        GridRow {
                            ForEach(0..<7, id: \.self) { col in
                                dateButton(days[row * 7 + col], occupied: index.marks[row * 7 + col], calendar: cal)
                            }
                        }
                    }
                }
            }
            .frame(width: 266, height: 236).card(tint: Ink.mint)
            VStack(spacing: 0) {
                let weekday = AgendaDisplay.weekdays[((parts.weekday ?? 2) + 5) % 7]
                let title = "\(parts.month ?? 0) 月 \(parts.day ?? 0) 日  周" + weekday
                AgendaDay(title: title, events: index.selected, date: selection, loading: agenda.isLoading,
                          connected: agenda.connected || agenda.isDemo, status: agenda.isDemo ? "" : agenda.status)
                    .id(selection)
            }.padding(.horizontal, 14).frame(width: 290, height: 236).card(tint: Ink.blue)
        }
    }

    private func dateButton(_ day: Date, occupied: Bool, calendar: Calendar) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: agenda.selectedDate)
        let current = calendar.isDate(day, equalTo: agenda.selectedDate, toGranularity: .month)
        let today = calendar.isDateInToday(day)
        let marked = current && occupied
        let number = calendar.component(.day, from: day)
        let month = calendar.component(.month, from: day)
        return Button { agenda.select(day) } label: {
            Text("\(number)").font(.system(size: 12, weight: today || selected ? .bold : .medium))
                .monospacedDigit()
                .foregroundStyle(selected ? Ink.backdrop : today ? Ink.mint : current ? .white : Ink.muted.opacity(0.62))
                .frame(width: 32, height: 27)
                .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Ink.mint : .clear))
                .overlay(alignment: .bottom) {
                    if marked {
                        Circle().fill(selected ? Ink.backdrop : Ink.mint).frame(width: 3.5, height: 3.5).padding(.bottom, 2)
                    }
                }
        }
        .buttonStyle(DeckButtonStyle(tint: Ink.mint))
        .accessibilityLabel("\(month) 月 \(number) 日" + (today ? "，今天" : "") + (marked ? "，有日程" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct AgendaDay: View {
    let title: String
    let events: [AgendaEvent]
    let date: Date
    let loading: Bool
    let connected: Bool
    let status: String
    @State private var page = 0

    var body: some View {
        let last = max(0, events.count - 1) / 4
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 1)
                if !events.isEmpty { Text("\(events.count) 项").foregroundStyle(Ink.muted) }
                TodayPager(page: $page, last: last)
            }.frame(height: 28)
            if loading || events.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: loading ? "hourglass" : connected ? "calendar" : "calendar.badge.plus")
                        .font(.system(size: 24)).foregroundStyle(Ink.blue)
                    Text(!status.isEmpty ? status : loading ? "读取中…" : connected ? "当日暂无日程" : "连接系统日历")
                        .font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center)
                    if !connected && !loading && status.isEmpty {
                        Text("点击「连接日历」并允许完全访问，即可在本机查看当月日程。")
                            .foregroundStyle(Ink.muted).multilineTextAlignment(.center)
                            .lineSpacing(3).padding(.horizontal, 14)
                    } else if !connected && !loading {
                        Text("检查「隐私与安全性」中的日历权限后重新连接。")
                            .foregroundStyle(Ink.muted).multilineTextAlignment(.center)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ForEach(events.dropFirst(min(last, page) * 4).prefix(4)) { event in
                        HStack(spacing: 10) {
                            Capsule().fill(event.allDay ? Ink.apricot : Ink.blue).frame(width: 3, height: 29)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: event.title.isEmpty ? "无标题日程" : event.title)
                                    .lineLimit(1).font(.system(size: 13, weight: .medium))
                                Text(AgendaDisplay.time(event, on: date, calendar: AgendaDisplay.calendar))
                                    .foregroundStyle(Ink.muted).monospacedDigit().font(.system(size: 11.5))
                            }
                            Spacer(minLength: 0)
                        }.frame(height: 46).help(event.title).accessibilityElement(children: .combine)
                        .overlay(alignment: .top) { Rectangle().fill(Ink.rule).frame(height: 0.75) }
                    }
                }.frame(maxHeight: .infinity, alignment: .top)
            }
        }.padding(.vertical, 10)
        .onChange(of: last) { _, n in page = min(page, n) }
    }
}
