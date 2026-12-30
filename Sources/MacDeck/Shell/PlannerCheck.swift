import AppKit

extension PlannerEditor {
    static func selfTest() -> [String] {
        guard let zone = TimeZone(identifier: "America/Los_Angeles") else { return ["Missing planner test time zone"] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let initial = Date(timeIntervalSince1970: 1_710_086_400)
        let nextDay = initial.addingTimeInterval(26 * 3600)
        let state = DeckState(now: initial, zone: zone)
        state.refreshPlannerDate(now: nextDay, zone: zone)
        guard state.plannerDate == calendar.startOfDay(for: nextDay),
              let newZone = TimeZone(identifier: "Asia/Shanghai") else { return ["Planner rollover"] }
        let anchored = calendar.startOfDay(for: initial)
        state.plannerDate = anchored
        state.refreshPlannerDate(now: nextDay, zone: newZone)
        let components = calendar.dateComponents([.year, .month, .day], from: anchored)
        var destination = calendar
        destination.timeZone = newZone
        guard state.plannerDate == destination.date(from: components) else { return ["Planner day lost on zone change"] }
        for (month, day, hours) in [(3, 10, 23), (11, 3, 25), (2, 29, 24)] {
            guard let date = calendar.date(from: DateComponents(year: 2024, month: month, day: day, hour: 10)),
                  let interval = calendar.dateInterval(of: .day, for: date) else { return ["Invalid planner fixture"] }
            let end = date.addingTimeInterval(3600)
            let allDay = boundaries(date, end, allDay: true, calendar: calendar)
            let timed = boundaries(date, end, allDay: false, calendar: calendar)
            guard allDay.start == interval.start, allDay.end == interval.end,
                  allDay.end.timeIntervalSince(allDay.start) == TimeInterval(hours * 3600),
                  timed.start == date, timed.end == end else { return ["Planner inclusive end, DST or timed range"] }
        }
        return []
    }
}

extension OfflineChecks {
    /// Exercise native controls and the same readback as the real sheets,
    /// without attaching a window, requesting focus or accessing a store.
    static func checkPlanFields() throws {
        let calendar = Calendar(identifier: .gregorian)
        guard let day = calendar.date(from: DateComponents(year: 2024, month: 2, day: 29)),
              let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) else {
            throw CheckFailure("Missing control test dates")
        }
        let sample = PlanEvent(title: "演示", body: "第一行\n第二行", start: day.addingTimeInterval(36_000),
                               end: day.addingTimeInterval(39_600), recurrence: .weekdays, reminderMinutes: 37)
        let fields = PlanFields(title: sample.title, isEvent: true)
        fields.setEvent(sample, start: sample.start, end: sample.end, calendar: calendar)
        guard fields.event(original: sample, calendar: calendar) == sample,
              fields.start.datePickerElements.contains(.hourMinute) else {
            throw CheckFailure("Native event fields lost time, recurrence, body or reminder")
        }
        fields.option.state = .on
        fields.adjustDates()
        fields.repeating.selectItem(withTitle: PlanRepeat.monthly.title)
        let allDay = fields.event(original: sample, calendar: calendar)
        guard allDay.allDay, allDay.recurrence == .monthly, allDay.start == day, allDay.end == tomorrow,
              !fields.end.datePickerElements.contains(.hourMinute) else { throw CheckFailure("All-day fields") }
        let edit = PlanFields(title: allDay.title, isEvent: true)
        edit.setEvent(allDay, start: allDay.start, end: allDay.end, calendar: calendar)
        guard edit.event(original: allDay, calendar: calendar) == allDay else {
            throw CheckFailure("All-day edit changed the last included day")
        }
        let todo = PlanTodo(title: "演示待办", day: day, done: true)
        let form = PlanFields(title: todo.title, isEvent: false)
        form.start.dateValue = day
        form.option.state = .on
        form.adjustDates()
        let anytime = form.todo(original: todo)
        guard !form.start.isEnabled, anytime.day == nil, anytime.done else { throw CheckFailure("Long-term todo field") }
        form.option.state = .off
        form.adjustDates()
        guard form.start.isEnabled, form.todo(original: anytime) == todo else { throw CheckFailure("Dated todo field") }
        for pane in [fields, edit, form] {
            pane.layoutSubtreeIfNeeded()
            guard pane.window == nil, pane.bounds.width <= 400, pane.bounds.height <= 245,
                  pane.subviews.allSatisfy({ pane.bounds.contains($0.frame) && !$0.frame.isEmpty }) else {
                throw CheckFailure("Unexpected offscreen form dimensions or window")
            }
        }
        print("PASS: offscreen planner control bounds, date and time, body, repeat, reminder, all-day and anytime round trips")
    }

    static func plannerSmoke() throws {
        var fixture: PlannerModel?
        try withKeyboardPreview(page: .planner, label: "Planner", prepare: { model in
            guard model.isDemo, model.planner.isDemo, model.agenda.isDemo, !model.agenda.connected else {
                throw CheckFailure("Planner checks require an isolated demo")
            }
            fixture = model.planner
        }) { window in
            let state = window.state
            guard let planner = fixture, planner.isDemo, let host = state.sheetHost else {
                throw CheckFailure("Missing isolated planner or host")
            }
            @MainActor func wait(_ stage: String, until ready: @MainActor () -> Bool) async throws {
                let deadline = ContinuousClock.now.advanced(by: .seconds(3))
                while !ready() {
                    guard ContinuousClock.now < deadline, planner.isDemo, state.expanded,
                          state.page == .planner, window.isVisible else {
                        throw CheckFailure("Planner \(stage) (pinned=\(state.pinned), hostKey=\(host.isKeyWindow), " +
                            "sheet=\(state.showingSheet), sheetKey=\(host.attachedSheet?.isKeyWindow == true))")
                    }
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            @MainActor func sheet(_ id: String? = nil) async throws -> NSWindow {
                try await wait("sheet focus") {
                    guard let sheet = host.attachedSheet, sheet.isKeyWindow, state.pinned,
                          state.showingSheet, let content = sheet.contentView else { return false }
                    guard let id else { return button("删除", in: content) != nil }
                    guard let input = field(id, in: content), let editor = input.currentEditor() else { return false }
                    return editor === sheet.firstResponder
                }
                guard let sheet = host.attachedSheet else { throw CheckFailure("Missing planner sheet") }
                return sheet
            }
            @MainActor func finish(_ title: String, in sheet: NSWindow) async throws {
                guard let control = button(title, in: sheet.contentView), control.isEnabled else {
                    throw CheckFailure("Missing planner action: \(title)")
                }
                control.performClick(nil)
                try await wait("return from \(title)") {
                    !state.showingSheet && host.attachedSheet == nil && state.wantsKeyboard && window.isKey
                }
            }
            @MainActor func type(_ text: String, key: UInt16, in sheet: NSWindow) async throws {
                try press(text, key, in: sheet)
                try await wait("typing") { (sheet.firstResponder as? NSTextView)?.string == text }
            }
            let events = planner.events
            let todos = planner.todos
            let day = state.plannerDate
            PlannerEditor.event(model: planner, state: state, date: day)
            let add = try await sheet("plan-event-title")
            try await type("x", key: 7, in: add)
            guard let fields = field("plan-event-title", in: add.contentView)?.superview as? PlanFields else {
                throw CheckFailure("Missing planner event controls")
            }
            fields.body.string = "Demo\nNotes"
            fields.option.performClick(nil)
            fields.repeating.selectItem(withTitle: PlanRepeat.weekly.title)
            try await finish("添加", in: add)
            guard planner.events.count == events.count + 1, let newEvent = planner.events.last,
                  newEvent.title == "x", newEvent.body == "Demo\nNotes", newEvent.recurrence == .weekly,
                  newEvent.allDay, newEvent.start == day, newEvent.end > day else {
                throw CheckFailure("All-day repeating event submit")
            }
            PlannerEditor.event(model: planner, state: state, date: day, original: newEvent)
            try await finish("取消", in: sheet("plan-event-title"))
            guard planner.events.last == newEvent else { throw CheckFailure("Cancelled edit changed event") }
            PlannerEditor.remove(newEvent, model: planner, state: state)
            try await finish("删除", in: sheet())
            guard planner.events == events else { throw CheckFailure("Deleting series changed other events") }

            state.plannerSection = .todos
            PlannerEditor.todo(model: planner, state: state, date: day)
            let todo = try await sheet("plan-todo-title")
            try await type("y", key: 16, in: todo)
            try await finish("添加", in: todo)
            guard let item = planner.todos.last, item.day == day, item.title == "y", planner.toggle(item) == nil,
                  let done = planner.todos.last, done.done else { throw CheckFailure("Dated todo submit or completion") }
            PlannerEditor.todo(model: planner, state: state, date: day, original: done)
            let edit = try await sheet("plan-todo-title")
            guard let option = button("长期待办", in: edit.contentView) else { throw CheckFailure("No anytime control") }
            option.performClick(nil)
            try await finish("保存", in: edit)
            guard let anytime = planner.todos.last, anytime.id == item.id, anytime.day == nil, anytime.done else {
                throw CheckFailure("Rescheduled todo lost identity or completion")
            }
            PlannerEditor.convert(anytime, model: planner, state: state, date: day)
            try await finish("保存", in: sheet("plan-event-title"))
            guard state.plannerSection == .events, planner.todos == todos, let converted = planner.events.last,
                  converted.title == item.title else { throw CheckFailure("Atomic todo conversion") }
            PlannerEditor.remove(converted, model: planner, state: state)
            try await finish("删除", in: sheet())
            guard planner.events == events, planner.todos == todos else { throw CheckFailure("Planner demo restoration") }

            state.plannerSection = .note
            try await Task.sleep(for: .milliseconds(200))
            try press("f", 3, in: host, modifiers: .command)
            try await wait("note focus") { (host.firstResponder as? NSTextView)?.isEditable == true }
            try press("z", 6, in: host)
            try await wait("note auto-save") { planner.note(on: day).contains("z") }
            try press("\u{1b}", 53, in: host)
        }
        print("PASS: native planner sheets, repeating event, cancel, delete, completed todo, reschedule, conversion, note auto-save and Esc")
    }
}
