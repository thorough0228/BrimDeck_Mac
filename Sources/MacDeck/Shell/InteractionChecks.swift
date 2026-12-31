import AppKit

extension OfflineChecks {
    /// State and geometry only. No running app, defaults, files or physical screens.
    static func interactionChecks() -> [String] {
        var failures: [String] = []
        let frame = CGRect(x: -1512, y: -240, width: 1512, height: 982)
        let cutout = DeckLayout(frame: frame, visible: frame, inset: 38,
            left: CGRect(x: -1512, y: 704, width: 660, height: 38),
            right: CGRect(x: -660, y: 704, width: 660, height: 38), style: .automatic)
        for layout in [cutout, DeckLayout(frame: frame, visible: frame, style: .capsule),
                       DeckLayout(frame: frame, visible: frame, style: .line)] {
            let r = layout.compactRect
            func side(_ x: CGFloat) -> Bool? { layout.compactRightSide(at: CGPoint(x: x, y: r.midY)) }
            if side(r.minX + 12) != (layout.isLine ? nil : false) || side(r.maxX - 12) != (layout.isLine ? nil : true) ||
                side(r.midX) != (layout.isLine || layout.gap > 0 ? nil : true) ||
                layout.compactRightSide(at: r.origin) != nil || side(r.maxX + 1) != nil {
                failures.append("Compact content hit regions")
            }
        }
        let model = DashboardModel()
        model.showUsagePreview(.multiple)
        let a = DeckState(), b = DeckState()
        a.page = .transfer
        a.expanded = true
        a.pinned = true
        b.openCompact(.transferFiles, model: model)
        if b.page != .transfer || b.transferSection != .files || a.transferSection != .clipboard ||
            a.page != .transfer || !a.wantsKeyboard || b.wantsKeyboard {
            failures.append("Transfer route affected another display's editor")
        }
        b.openCompact(.usage(index: 99), model: model)
        if b.page != .usage || b.usagePage != 1 { failures.append("Compact quota page bounds") }
        b.openCompact(.usage(index: 0), model: model)
        if b.usagePage != 0 { failures.append("Compact left resets usage page") }
        let day = Date(timeIntervalSince1970: 1_710_050_400)
        b.openCompact(.planner(date: day, section: .todos), model: model)
        if b.page != .planner || b.plannerSection != .todos || b.plannerDate != Calendar.current.startOfDay(for: day) {
            failures.append("Compact plan date or section")
        }
        b.inboxFilter = InboxFilter(kind: .sessions, query: "demo", unreadOnly: true)
        b.openCompact(.notifications, model: model)
        if b.page != .notifications || b.inboxFilter.active { failures.append("Compact notification route filtered") }
        b.openCompact(.weather, model: model)
        if b.page != .weather { failures.append("Weather compact route") }
        b.openCompact(.sessions, model: model)
        b.stepPage(by: 1)
        if b.page != .sessions { failures.append("Hidden page took navigation") }
        b.expanded = true
        b.page = .usage
        b.stepPage(by: -1)
        for next in DeckPage.navigationOrder.dropFirst() {
            b.stepPage(by: 1)
            if b.page != next { failures.append("Visual navigation order") }
        }
        b.stepPage(by: 1)
        if b.page != .settings || b.wantsKeyboard { failures.append("Navigation wrapped or pinned") }
        var gesture = NavigationScroll()
        func scroll(_ delta: CGFloat, _ phase: NSEvent.Phase, allowed: Bool = true,
                    momentum: NSEvent.Phase = [], precise: Bool = true, time: TimeInterval = 0) -> Int? {
            gesture.step(x: 0, y: delta, precise: precise, phase: phase, momentum: momentum, time: time, allowed: allowed)
        }
        if scroll(-6, .began) != nil || scroll(-9, .changed) != nil || scroll(-4, .changed) != 1 ||
            scroll(55, .changed) != nil || scroll(55, .ended) != nil || scroll(55, [], momentum: .changed) != nil ||
            scroll(1, .began, allowed: false) != nil || scroll(70, .changed) != nil ||
            scroll(0, .cancelled) != nil || scroll(50, .began) != -1 || scroll(0, .ended) != nil ||
            scroll(-80, []) != 1 || scroll(-80, [], time: 0.2) != nil || scroll(80, [], time: 0.5) != -1 ||
            scroll(-1, [], precise: false) != 1 || scroll(1, [], precise: false) != -1 {
            failures.append("Scroll threshold, inertia, edge entry or wheel")
        }
        return failures
    }

    /// Only local events on two click-through fixture windows. The second
    /// window represents an independent display, without requiring extra hardware.
    static func interactionSmoke() throws {
        var demo: DashboardModel?
        try withKeyboardPreview(page: .usage, label: "Interactions", clickThrough: true, prepare: { model in
            guard model.isDemo, model.inbox.isDemo, model.transfer.isDemo else { throw CheckFailure("Missing demo") }
            demo = model
        }) { window in
            let state = window.state
            guard let model = demo, let host = state.sheetHost, let screen = host.screen,
                  window.isIgnoringMouse else { throw CheckFailure("Expected a click-through demo host") }
            let layout = DeckLayout(screen: screen, style: .automatic)
            let baseline = NSApp.isActive
            @MainActor func wait(_ label: String, until ready: @MainActor () -> Bool) async throws {
                let deadline = ContinuousClock.now.advanced(by: .seconds(3))
                while !ready() {
                    guard model.isDemo, model.inbox.isDemo, ContinuousClock.now < deadline else {
                        throw CheckFailure("Interaction \(label) (\(state.page), key=\(window.isKey), pin=\(state.pinned))")
                    }
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            // Construct a local scroll event. No event tap, CGEvent.post or real pointer movement.
            @MainActor func wheel(_ delta: Int32, overHeader: Bool) throws {
                window.flushDisplay()
                guard let item = state.navigationViews.allObjects.first(where: { $0.window === host }),
                      let first = NSScreen.screens.first,
                      let raw = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                        wheel1: delta, wheel2: 0, wheel3: 0) else { throw CheckFailure("No wheel target") }
                let bounds = item.convert(item.bounds, to: nil)
                let target = host.convertPoint(toScreen: CGPoint(x: bounds.midX, y: overHeader ? bounds.midY : host.frame.height / 2))
                raw.location = CGPoint(x: target.x, y: first.frame.maxY - target.y)
                guard let event = NSEvent(cgEvent: raw) else { throw CheckFailure("Synthetic wheel") }
                let point = event.window == nil ? host.convertPoint(fromScreen: event.locationInWindow) : event.locationInWindow
                let inStrip = state.navigationViews.allObjects.contains {
                    $0.window === host && $0.convert($0.bounds, to: nil).contains(point)
                }
                guard inStrip == overHeader else {
                    throw CheckFailure("Synthetic wheel missed target (overHeader=\(overHeader), point=\(point), bounds=\(bounds), local=\(event.window != nil))")
                }
                host.sendEvent(event)
            }
            try wheel(-1, overHeader: false)
            guard state.page == .usage else { throw CheckFailure("Body wheel changed page") }
            try wheel(-1, overHeader: true)
            guard state.page == .sessions, !window.isKey, !state.pinned, NSApp.isActive == baseline else {
                throw CheckFailure("Nonactivating header wheel")
            }
            try wheel(1, overHeader: true)
            try wheel(1, overHeader: true)
            guard state.page == .usage else { throw CheckFailure("Wheel wrapped at first page") }

            window.expand(pinned: true, page: .system)
            try await wait("pin") { window.isKey }
            try press("\t", 48, in: host, modifiers: .control)
            try await wait("Control-Tab to devices") { state.page == .devices }
            try press("\t", 48, in: host, modifiers: [.control, .shift])
            try await wait("Control-Shift-Tab back") { state.page == .system }
            try press("9", 25, in: host, modifiers: .command)
            try await wait("notifications") { state.page == .notifications }
            try await Task.sleep(for: .milliseconds(120))
            try press("f", 3, in: host, modifiers: .command)
            try await wait("inbox editor") {
                state.onCancelSearch != nil && (host.firstResponder as? NSTextView)?.isEditable == true
            }
            for (letter, code) in zip(["c", "o", "d", "e", "x"], [8, 31, 2, 14, 7]) {
                try press(letter, UInt16(code), in: host)
            }
            try await wait("notification query") { state.inboxFilter.query == "codex" }
            guard !state.inboxFilter.matches(model.inbox.items).isEmpty else { throw CheckFailure("Empty query result") }
            try wheel(-1, overHeader: false)
            try wheel(-1, overHeader: true)
            guard state.page == .notifications, state.inboxFilter.query == "codex" else {
                throw CheckFailure("Wheel interrupted editing")
            }
            try press("a", 0, in: host, modifiers: .command)
            try await wait("select all") { (host.firstResponder as? NSTextView)?.selectedRange().length == 5 }
            try press("\u{7f}", 51, in: host)
            try await wait("clear query") { state.inboxFilter.query.isEmpty }
            try press("c", 8, in: host)
            try await wait("query after clear") { state.inboxFilter.query == "c" }
            try press("\u{1b}", 53, in: host)
            try await wait("dismiss search only") {
                state.inboxFilter.query.isEmpty && state.onCancelSearch == nil && state.page == .notifications &&
                    state.expanded && state.pinned && window.isKey
            }
            // A visible filter can also be cleared directly when the editor is closed.
            state.inboxFilter = InboxFilter(kind: .sessions, query: "Codex", unreadOnly: true)
            try await Task.sleep(for: .milliseconds(180))
            let scale = min(host.frame.width / DeckLayout.dashboard.width, host.frame.height / DeckLayout.dashboard.height)
            let clear = CGPoint(x: host.frame.width / 2 - scale, y: host.frame.height / 2 + 118 * scale)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let click = NSEvent.mouseEvent(with: type, location: clear, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) else {
                    throw CheckFailure("Synthetic reset button")
                }
                NSApp.postEvent(click, atStart: false)
            }
            try await wait("reset filters button") { state.inboxFilter == InboxFilter() && state.expanded && window.isKey }
            try press("\u{1b}", 53, in: host)
            try await wait("Esc release") { !state.expanded && window.settled && !window.isKey }

            let capsule = DeckLayout(screen: screen, style: .capsule)
            var cursor = CGPoint(x: capsule.detailRect.midX, y: capsule.detailRect.midY)
            let other = IslandWindow(model: model, layout: capsule, interactive: false, pointer: { (cursor, false) })
            defer { other.stop() }
            guard let target = other.state.sheetHost else { throw CheckFailure("Missing second host") }
            other.configure(capsule, hover: true, passThrough: false, hidden: false, speed: .fast)
            window.stop()
            cursor = CGPoint(x: capsule.compactRect.maxX - 30, y: capsule.compactRect.midY)
            guard let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: target.convertPoint(fromScreen: cursor),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                context: nil, eventNumber: 1, trackingNumber: 0, userData: nil) else { throw CheckFailure("Synthetic entry") }
            target.mouseEntered(with: enter)
            try await wait("right wing hover") { other.showingDetail && other.settled }
            guard other.state.page == .sessions, !other.isKey, !other.state.pinned else {
                throw CheckFailure("Right wing route or focus")
            }
            other.collapse(immediate: true)
            cursor.x = capsule.compactRect.minX + 30
            guard let click = NSEvent.mouseEvent(with: .leftMouseDown, location: target.convertPoint(fromScreen: cursor),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: target.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else { throw CheckFailure("Synthetic click") }
            target.sendEvent(click)
            try await wait("left wing click") { other.state.page == .usage && other.state.pinned && other.isKey && other.settled }
            other.collapse(immediate: true)
            other.configure(capsule, hover: false, passThrough: true, hidden: false, followCompact: false)
            other.state.page = .music
            other.expand(pinned: false, compactPoint: cursor)
            guard other.state.page == .music else { throw CheckFailure("Disabled compact routing") }
            other.stop()

            let panels = [window, other]
            IslandWindow.presentTemporarily(other, among: panels, on: capsule, page: .transfer)
            try await wait("temporary second screen") { other.isKey && other.settled }
            guard !window.isVisible, other.temporary, other.state.page == .transfer else {
                throw CheckFailure("Temporary opening exposed another panel")
            }
            IslandWindow.presentTemporarily(window, among: panels, on: layout, page: .usage)
            try await wait("temporary handoff") { window.isKey && window.settled }
            guard !other.isVisible, !other.temporary, window.temporary else { throw CheckFailure("Temporary handoff") }
            try press("\u{1b}", 53, in: host)
            try await wait("restore hidden") { !window.isVisible && !window.temporary && !window.acceptsKeyboard }
            window.configure(layout, hover: false, passThrough: false, hidden: false)
        }
        print("PASS: compact routing, toolbar wheel, Control-Tab, inbox search/clear/Esc, hidden display isolation and focus release")
    }
}
