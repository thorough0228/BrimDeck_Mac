import SwiftUI

/// Stored plans and the optional EventKit overlay share a chronological list.
/// Only locally authored items carry edit and removal actions.
struct PlannerRow: Identifiable {
    let event: AgendaEvent
    let plan: PlanEvent?
    var id: String { (plan == nil ? "read-" : "local-") + event.id }

    static func rows(_ occurrences: [PlanOccurrence], _ external: [AgendaEvent]) -> [Self] {
        let local = occurrences.map { item in
            Self(event: .init(id: item.id, title: item.event.title, start: item.start, end: item.end,
                              allDay: item.event.allDay), plan: item.event)
        }
        return (local + external.map { Self(event: $0, plan: nil) }).sorted {
            if $0.event.allDay != $1.event.allDay { return $0.event.allDay }
            if $0.event.start != $1.event.start { return $0.event.start < $1.event.start }
            return $0.id < $1.id
        }
    }

    func detail(at now: Date) -> String {
        if event.end <= now { return plan == nil ? "已结束 · 系统日历" : "已结束" }
        if event.start <= now {
            let minutes = Int(ceil(event.end.timeIntervalSince(now) / 60))
            return "进行中 · 还剩 \(minutes) 分钟"
        }
        var info = [String]()
        if let plan {
            if plan.recurrence != .none { info.append(plan.recurrence.title) }
            if let lead = plan.reminderMinutes {
                info.append(lead == 0 ? "准时提醒" : "提前 \(lead) 分钟提醒")
            }
            if info.isEmpty, let text = plan.body.split(whereSeparator: \.isNewline).first { info.append(String(text)) }
        } else { info.append("系统日历 · 只读") }
        return info.isEmpty ? "本地日程" : info.joined(separator: " · ")
    }
}

struct PlannerPage: View {
    @ObservedObject var planner: PlannerModel
    @ObservedObject var agenda: AgendaModel
    let drafts: PlanDrafts
    @ObservedObject var state: DeckState

    private var date: Date { state.plannerDate }

    var body: some View {
        HStack(spacing: 12) {
            PlannerCalendar(planner: planner, agenda: agenda, state: state)
            PlannerDay(planner: planner, drafts: drafts, state: state, date: date,
                       rows: PlannerRow.rows(planner.events(on: date), agenda.events(on: date)),
                       todos: planner.todos(on: date) + planner.anytime)
                .id(date)
        }
    }
}

private struct PlannerDay: View {
    @ObservedObject var planner: PlannerModel
    let drafts: PlanDrafts
    @ObservedObject var state: DeckState
    let date: Date
    let rows: [PlannerRow]
    let todos: [PlanTodo]
    @State private var eventPage = 0
    @State private var todoPage = 0

    private var heading: String {
        let c = AgendaDisplay.calendar.dateComponents([.month, .day, .weekday], from: date)
        return "\(c.month ?? 1)/\(c.day ?? 1) 周" + AgendaDisplay.weekdays[((c.weekday ?? 2) + 5) % 7]
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 3) {
                Text(heading).font(.system(size: 14, weight: .semibold)).padding(.leading, 3)
                Spacer(minLength: 1)
                tab(.events, "日程", count: rows.count)
                tab(.todos, "待办", count: todos.filter { !$0.done }.count)
                tab(.note, "便签")
            }.frame(height: 30)
            Rectangle().fill(Ink.rule).frame(height: 1)
            switch state.plannerSection {
            case .events:
                list(rows, page: $eventPage, title: "日程", icon: "calendar.badge.plus") { item in
                    PlannerEventView(item: item, date: date, planner: planner, state: state)
                } add: {
                    PlannerEditor.event(model: planner, state: state, date: date)
                }
            case .todos:
                list(todos, page: $todoPage, title: "待办", icon: "plus.circle") { item in
                    PlannerTodoView(todo: item, date: date, planner: planner, state: state)
                } add: {
                    PlannerEditor.todo(model: planner, state: state, date: date)
                }
            case .note:
                PlannerNote(planner: planner, drafts: drafts, state: state, date: date, demo: planner.isDemo)
            }
        }
        .padding(.horizontal, 11).frame(width: 334, height: 278)
        .card(tint: Ink.blue)
    }

    private func tab(_ section: PlannerSection, _ label: String, count: Int? = nil) -> some View {
        let selected = state.plannerSection == section
        let marked = section == .note && !planner.note(on: date).isEmpty
        let hint = marked ? "，有内容" : (count.map { "，\($0) 项" } ?? "")
        return Button { state.plannerSection = section } label: {
            HStack(spacing: 4) {
                Text(label).font(.system(size: 12.5, weight: .semibold))
                if let count {
                    Text(count > 99 ? "99+" : "\(count)").monospacedDigit().font(.system(size: 10.5))
                } else if marked {
                    Circle().fill(selected ? Ink.mint : Ink.purple).frame(width: 5, height: 5)
                }
            }.padding(.horizontal, 9).frame(height: 28)
        }.buttonStyle(DeckButtonStyle(tint: selected ? Ink.mint : .white, active: selected))
            .accessibilityAddTraits(selected ? .isSelected : []).accessibilityLabel(label + hint)
    }

    private func list<Item: Identifiable, Row: View>(_ items: [Item], page: Binding<Int>, title: String,
          icon: String, @ViewBuilder row: @escaping (Item) -> Row, add: @escaping () -> Void) -> some View {
        let last = max(0, items.count - 1) / 5
        return VStack(spacing: 4) {
            if items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: title == "日程" ? "calendar" : "checklist")
                        .font(.system(size: 25, weight: .medium)).foregroundStyle(Ink.blue)
                    Text("这一天还没有" + title).font(.system(size: 14, weight: .medium))
                    Text(title == "日程" ? "可以直接添加，无需连接系统日历" : "长期待办会出现在每一天")
                        .font(.system(size: 11.5)).foregroundStyle(Ink.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ForEach(items.dropFirst(min(last, page.wrappedValue) * 5).prefix(5)) { item in
                        row(item).frame(height: 38)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            HStack(spacing: 3) {
                TransferButton(title: "添加" + title, icon: icon, tint: Ink.mint, action: add)
                Spacer(minLength: 0)
                if title == "待办" && !items.isEmpty && last == 0 {
                    Text("已完成 \(todos.filter(\.done).count) / \(todos.count)").foregroundStyle(Ink.muted)
                        .font(.system(size: 11)).monospacedDigit()
                }
                PageStepper(page: page, last: last)
            }.frame(height: 28)
        }
        .frame(height: 222)
        .onChange(of: last) { _, changed in page.wrappedValue = min(changed, page.wrappedValue) }
    }
}

private struct PlannerEventView: View {
    let item: PlannerRow
    let date: Date
    let planner: PlannerModel
    @ObservedObject var state: DeckState
    @State private var now = Date()

    var body: some View {
        HStack(spacing: 1) {
            if let event = item.plan {
                Button { PlannerEditor.event(model: planner, state: state, date: date, original: event) } label: {
                    summary
                }.buttonStyle(DeckButtonStyle(tint: Ink.mint)).accessibilityHint("编辑日程")
                GlyphButton(icon: "trash", title: "删除日程") {
                    PlannerEditor.remove(event, model: planner, state: state)
                }
            } else {
                summary
                Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(Ink.muted).frame(width: 28)
                    .accessibilityLabel("系统日历，只读")
            }
        }
        .help(hint)
        .task(id: state.expanded ? [item.event.start, item.event.end] : []) { await updateTime() }
    }

    private var hint: String {
        let title = item.event.title.isEmpty ? "无标题日程" : item.event.title
        let time = AgendaDisplay.time(item.event, on: date, calendar: AgendaDisplay.calendar)
        let detail = item.detail(at: now)
        var lines = [title, time, detail]
        if let text = item.plan?.body, !text.isEmpty && text != detail { lines.append(text) }
        return lines.joined(separator: "\n")
    }

    private func updateTime() async {
        guard state.expanded else { return }
        while !Task.isCancelled {
            now = Date()
            let remaining = item.event.end.timeIntervalSince(now)
            guard remaining > 0 else { return }
            let delay = item.event.start > now ? item.event.start.timeIntervalSince(now)
                : remaining - (ceil(remaining / 60) - 1) * 60
            do { try await Task.sleep(for: .seconds(max(0.1, delay))) } catch { return }
        }
    }

    private var summary: some View {
        let event = item.event
        let past = event.end <= now
        let live = !past && event.start <= now
        let tint = live ? Ink.mint : (item.plan == nil ? Ink.blue : Ink.purple)
        let time = AgendaDisplay.time(event, on: date, calendar: AgendaDisplay.calendar)
        return HStack(spacing: 9) {
            VStack(spacing: 1) {
                if event.allDay {
                    Text("全天")
                } else {
                    ForEach(Array(time.components(separatedBy: " – ").enumerated()), id: \.offset) { index, text in
                        Text(text).foregroundStyle(index == 0 && !past ? .white : Ink.muted)
                    }
                }
            }
            .font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.72)
            .monospacedDigit().frame(width: 42)
            Capsule().fill(tint.opacity(past ? 0.52 : 1)).frame(width: 3, height: 27)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title.isEmpty ? "无标题日程" : event.title)
                    .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(past ? Ink.muted : .white)
                Text(item.detail(at: now))
                    .font(.system(size: 10.5)).foregroundStyle(live ? Ink.mint : Ink.muted)
            }.lineLimit(1)
            Spacer(minLength: 1)
        }
        .frame(height: 36).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct PlannerTodoView: View {
    let todo: PlanTodo
    let date: Date
    let planner: PlannerModel
    let state: DeckState

    var body: some View {
        HStack(spacing: 2) {
            Button { planner.toggle(todo) } label: {
                Image(systemName: todo.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16)).frame(width: 26, height: 30)
                    .foregroundStyle(todo.done ? Ink.mint : Ink.muted)
            }.buttonStyle(DeckButtonStyle()).accessibilityLabel((todo.done ? "恢复待办 " : "完成待办 ") + todo.title)
            Button { edit() } label: {
                HStack(spacing: 6) {
                    Text(todo.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        .foregroundStyle(todo.done ? Ink.muted : .white).strikethrough(todo.done)
                    Spacer(minLength: 0)
                    if todo.day == nil {
                        Text("长期").foregroundStyle(Ink.purple).font(.system(size: 10.5)).fixedSize()
                    } else if !todo.done && date < AgendaDisplay.calendar.startOfDay(for: Date()) {
                        Text("逾期").foregroundStyle(Ink.amber).font(.system(size: 10.5)).fixedSize()
                    }
                }.frame(height: 31)
            }.buttonStyle(DeckButtonStyle()).help(todo.title + " · 编辑或改期")
            GlyphButton(icon: "calendar.badge.clock", title: "编辑或改期") { edit() }
            GlyphButton(icon: "arrow.turn.up.right", title: "转为日程") {
                PlannerEditor.convert(todo, model: planner, state: state, date: date)
            }
            GlyphButton(icon: "trash", title: "删除待办") {
                PlannerEditor.remove(todo, model: planner, state: state)
            }
        }
    }

    private func edit() {
        PlannerEditor.todo(model: planner, state: state, date: date, original: todo)
    }
}

struct PlannerFooter: View {
    @ObservedObject var planner: PlannerModel
    @ObservedObject var agenda: AgendaModel
    @ObservedObject var state: DeckState

    var body: some View {
        let normal = planner.isDemo ? "演示计划仅本次有效 · 未读取系统日历" :
            agenda.connected ? "计划保存在本机 · 系统日历只读" : "计划仅保存在本机 · 可选接入只读日历"
        let agendaStatus = agenda.isDemo || agenda.status.isEmpty ? normal : agenda.status
        let text = planner.status.isEmpty ? agendaStatus : planner.status
        Label(text, systemImage: planner.status.isEmpty ? "lock" : "exclamationmark.triangle")
            .foregroundStyle(planner.status.isEmpty ? Ink.muted : Ink.amber)
            .help(text).minimumScaleFactor(0.83)
        Spacer(minLength: 2)
        if !agenda.isDemo {
            if agenda.connected {
                GlyphButton(icon: "arrow.clockwise", title: "刷新日历") { agenda.refresh() }
                    .disabled(agenda.isLoading)
                TransferButton(title: "断开日历", icon: "xmark.circle") { agenda.disconnect() }
                    .help("停止访问并清除日程。系统权限可在系统设置中撤销")
            } else {
                TransferButton(title: agenda.isLoading ? "连接中…" : "连接日历",
                               icon: "calendar.badge.plus", tint: Ink.mint) {
                    state.forInteraction()
                    agenda.connect()
                }.disabled(agenda.isLoading)
            }
        }
    }
}
