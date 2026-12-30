import AppKit

/// Local planner records only. Read-only Calendar rows have no editing path here.
@MainActor
enum PlannerEditor {
    static func event(model: PlannerModel, state: DeckState, date: Date, original: PlanEvent? = nil) {
        eventForm(model, state, date: date, original: original, replacing: nil)
    }

    static func convert(_ todo: PlanTodo, model: PlannerModel, state: DeckState, date: Date) {
        eventForm(model, state, date: date, original: nil, replacing: todo)
    }

    private static func eventForm(_ model: PlannerModel, _ state: DeckState, date: Date,
                                  original: PlanEvent?, replacing todo: PlanTodo?) {
        let fields = PlanFields(title: original?.title ?? todo?.title ?? "", isEvent: true)
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        let next = calendar.dateInterval(of: .hour, for: now)?.end ?? now
        let defaultHour = calendar.isDate(date, inSameDayAs: next) ? calendar.component(.hour, from: next) : 9
        let start = original?.start ?? calendar.date(bySettingHour: defaultHour, minute: 0, second: 0, of: date) ?? date
        let end = original?.end ?? start.addingTimeInterval(3600)
        fields.setEvent(original, start: start, end: end, calendar: calendar)
        let message = todo != nil ? "待办转为日程" : (original == nil ? "添加日程" : "编辑日程")
        let hint: String
        if todo != nil { hint = "保存后移除原待办。全天日程包含结束当天。" }
        else if let original, original.recurrence != .none { hint = "修改整个重复系列。全天日程包含结束当天。" }
        else { hint = "保存在 MacDeck 本机计划中。全天日程包含结束当天。" }
        present(fields, model: model, state: state, title: message, hint: hint, adding: original == nil && todo == nil) {
            if let original, !model.events.contains(original) { return "日程已更改，请取消并重新打开" }
            let event = fields.event(original: original, calendar: calendar)
            guard event.end > event.start else { return event.allDay ? "结束日不能早于开始日" : "结束时间必须晚于开始时间" }
            let issue: String?
            if let todo { issue = model.save(event, replacing: todo) }
            else { issue = model.save(event) }
            if issue == nil {
                if original?.start != event.start { state.plannerDate = calendar.startOfDay(for: event.start) }
                state.plannerSection = .events
            }
            return issue
        }
    }

    // The picker shows the final included date. Planner storage uses the next midnight.
    static func boundaries(_ start: Date, _ end: Date, allDay: Bool, calendar: Calendar) -> (start: Date, end: Date) {
        guard allDay else { return (start, end) }
        return (calendar.startOfDay(for: start), calendar.dateInterval(of: .day, for: end)?.end ?? end)
    }

    static func todo(model: PlannerModel, state: DeckState, date: Date, original: PlanTodo? = nil) {
        let fields = PlanFields(title: original?.title ?? "", isEvent: false)
        fields.start.dateValue = original?.day ?? date
        fields.option.state = original != nil && original?.day == nil ? .on : .off
        fields.adjustDates()
        present(fields, model: model, state: state, title: original == nil ? "添加待办" : "编辑待办",
                hint: "长期待办不限定日期，可在任意一天查看。", adding: original == nil) {
            if let original, !model.todos.contains(original) { return "待办已更改，请取消并重新打开" }
            let todo = fields.todo(original: original)
            if let issue = model.save(todo) { return issue }
            if let day = todo.day { state.plannerDate = day }
            state.plannerSection = .todos
            return nil
        }
    }

    private static func present(_ fields: PlanFields, model: PlannerModel, state: DeckState, title: String,
                                hint: String, adding: Bool, issue: String? = nil, commit: @escaping () -> String?) {
        let demo = model.isDemo
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = issue ?? hint
        if issue != nil { alert.alertStyle = .warning }
        alert.addButton(withTitle: adding ? "添加" : "保存")
        alert.addButton(withTitle: "取消")
        alert.accessoryView = fields
        alert.window.initialFirstResponder = fields.title
        state.present(alert) { response in
            guard response == .alertFirstButtonReturn, demo == model.isDemo, let error = commit() else { return }
            // Keep the original form, including body and dates, across validation failures.
            DispatchQueue.main.async {
                guard demo == model.isDemo, state.wantsKeyboard, state.page == .planner else { return }
                present(fields, model: model, state: state, title: title, hint: hint, adding: adding,
                        issue: error, commit: commit)
            }
        }
    }

    static func remove(_ item: PlanEvent, model: PlannerModel, state: DeckState) {
        confirm(item.title, model: model, state: state, series: item.recurrence != .none) { model.remove(item) }
    }

    static func remove(_ item: PlanTodo, model: PlannerModel, state: DeckState) {
        confirm(item.title, model: model, state: state, series: false) { model.remove(item) }
    }

    private static func confirm(_ title: String, model: PlannerModel, state: DeckState,
                                series: Bool, remove: @escaping () -> String?) {
        let demo = model.isDemo
        let alert = NSAlert()
        alert.messageText = series ? "删除整个重复系列？" : "删除这项计划？"
        alert.informativeText = "「\(title)」删除后无法恢复。"
        alert.addButton(withTitle: "删除").hasDestructiveAction = true
        alert.addButton(withTitle: "取消")
        state.present(alert) { response in
            guard response == .alertFirstButtonReturn, demo == model.isDemo, let issue = remove() else { return }
            DispatchQueue.main.async {
                guard demo == model.isDemo, state.wantsKeyboard else { return }
                let warning = NSAlert()
                warning.messageText = "无法删除"
                warning.informativeText = issue
                warning.addButton(withTitle: "知道了")
                state.present(warning) { _ in }
            }
        }
    }
}

@MainActor
final class PlanFields: NSView {
    let title = NSTextField()
    let body = NSTextView()
    let start = NSDatePicker()
    let end = NSDatePicker()
    let option: NSButton
    let repeating = NSPopUpButton()
    private let reminders = NSPopUpButton()
    private var minutes: [Int?] = [nil, 0, 5, 10, 15, 30, 60, 120, 1440, 2880, 10080]
    private let isEvent: Bool

    init(title text: String, isEvent: Bool) {
        self.isEvent = isEvent
        option = NSButton(checkboxWithTitle: isEvent ? "全天" : "长期待办", target: nil, action: nil)
        let height: CGFloat = isEvent ? 238 : 80
        super.init(frame: NSRect(x: 0, y: 0, width: 374, height: height))
        title.identifier = NSUserInterfaceItemIdentifier(isEvent ? "plan-event-title" : "plan-todo-title")
        title.placeholderString = "1–120 个字符"
        title.stringValue = text
        title.cell?.usesSingleLineMode = true
        title.cell?.isScrollable = true
        row("标题", title, y: height - 32)
        row(isEvent ? "开始" : "日期", start, y: height - 69, width: isEvent ? 222 : 194)
        start.datePickerStyle = .textFieldAndStepper
        start.datePickerElements = .yearMonthDay
        start.isBezeled = true
        option.frame = NSRect(x: isEvent ? 293 : 266, y: height - 68, width: isEvent ? 80 : 107, height: 24)
        option.target = self
        option.action = #selector(adjustDates)
        addSubview(option)
        title.nextKeyView = start
        guard isEvent else { return }
        end.datePickerStyle = .textFieldAndStepper
        end.isBezeled = true
        row("结束", end, y: height - 105, width: 222)
        row("重复", repeating, y: height - 141, width: 113)
        row("提醒", reminders, y: height - 141, x: 174, width: 150)
        repeating.addItems(withTitles: PlanRepeat.allCases.map(\.title))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 324, height: 78))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        body.frame = NSRect(origin: .zero, size: scroll.contentSize)
        body.isRichText = false
        body.allowsUndo = true
        body.isHorizontallyResizable = false
        body.isVerticallyResizable = true
        body.autoresizingMask = [.width]
        body.textContainer?.widthTracksTextView = true
        body.textContainerInset = NSSize(width: 3, height: 5)
        body.font = .systemFont(ofSize: 13)
        body.setAccessibilityLabel("正文")
        scroll.documentView = body
        row("正文", scroll, y: 6, height: 78)
        start.nextKeyView = end
        end.nextKeyView = repeating
        repeating.nextKeyView = reminders
        reminders.nextKeyView = body
    }

    required init?(coder: NSCoder) { nil }

    private func row(_ text: String, _ view: NSView, y: CGFloat, x: CGFloat = 0,
                     width: CGFloat = 324, height: CGFloat = 26) {
        let label = NSTextField(labelWithString: text)
        label.frame = NSRect(x: x, y: y + height - 23, width: 44, height: 20)
        addSubview(label)
        view.frame = NSRect(x: x + 50, y: y, width: width, height: height)
        view.setAccessibilityLabel(text)
        addSubview(view)
    }

    func setEvent(_ event: PlanEvent?, start: Date, end: Date, calendar: Calendar) {
        body.string = event?.body ?? ""
        let allDay = event?.allDay == true
        option.state = allDay ? .on : .off
        self.start.dateValue = start
        self.end.dateValue = allDay ? (calendar.date(byAdding: .day, value: -1, to: end) ?? end) : end
        repeating.selectItem(withTitle: (event?.recurrence ?? .none).title)
        if let lead = event?.reminderMinutes, !minutes.contains(lead) { minutes.append(lead) }
        for value in minutes {
            guard let value else { reminders.addItem(withTitle: "不提醒"); continue }
            if value == 0 { reminders.addItem(withTitle: "准时提醒") }
            else if value % 1440 == 0 { reminders.addItem(withTitle: "提前 \(value / 1440) 天") }
            else if value % 60 == 0 { reminders.addItem(withTitle: "提前 \(value / 60) 小时") }
            else { reminders.addItem(withTitle: "提前 \(value) 分钟") }
        }
        reminders.selectItem(at: minutes.firstIndex(of: event?.reminderMinutes) ?? 0)
        adjustDates()
    }

    func event(original: PlanEvent?, calendar: Calendar) -> PlanEvent {
        let allDay = option.state == .on
        let range = PlannerEditor.boundaries(start.dateValue, end.dateValue, allDay: allDay, calendar: calendar)
        let repeatIndex = repeating.indexOfSelectedItem
        let leadIndex = reminders.indexOfSelectedItem
        let rules = PlanRepeat.allCases
        return PlanEvent(id: original?.id ?? UUID(), title: title.stringValue, body: body.string,
            start: range.start, end: range.end, allDay: allDay,
            recurrence: rules.indices.contains(repeatIndex) ? rules[repeatIndex] : .none,
            reminderMinutes: minutes.indices.contains(leadIndex) ? minutes[leadIndex] : nil)
    }

    func todo(original: PlanTodo?) -> PlanTodo {
        let day = option.state == .on ? nil : Calendar.current.startOfDay(for: start.dateValue)
        return PlanTodo(id: original?.id ?? UUID(), title: title.stringValue, day: day, done: original?.done ?? false)
    }

    @objc func adjustDates() {
        guard isEvent else { start.isEnabled = option.state == .off; return }
        let compact = option.state == .on
        for picker in [start, end] {
            picker.datePickerElements = compact ? [.yearMonthDay] : [.yearMonthDay, .hourMinute]
        }
        if !compact, end.dateValue == start.dateValue {
            end.dateValue = start.dateValue.addingTimeInterval(3600)
        }
    }
}
