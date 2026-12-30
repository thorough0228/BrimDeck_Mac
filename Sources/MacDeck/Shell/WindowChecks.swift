import AppKit

extension DeckLayout {
    /// No window server, user defaults, or live model required.
    @MainActor static func selfTest() -> [String] {
        var errors: [String] = []
        if PerformanceCheck.duration([]) != 600 || PerformanceCheck.duration(["10"]) != 10 ||
            PerformanceCheck.duration(["600"]) != 600 || PerformanceCheck.duration(["9"]) != nil ||
            PerformanceCheck.duration(["601"]) != nil || PerformanceCheck.duration(["10", "20"]) != nil ||
            PerformanceCheck.duration(["10.5"]) != nil || PerformanceCheck.median([8, 1, 4, 2]) != 3 ||
            PerformanceCheck.median([4, 1, 2]) != 2 {
            errors.append("performance measurement bounds or median")
        }
        let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 0, y: 64, width: 1512, height: 880)
        let left = CGRect(x: 0, y: 944, width: 660, height: 38)
        let right = CGRect(x: 852, y: 944, width: 660, height: 38)
        let notch = DeckLayout(frame: main, visible: visible, inset: 38, left: left, right: right, style: .automatic)
        if notch.gap != 196 || notch.compactRect.midX != 756 || notch.compactRect.maxY != main.maxY
            || notch.compactRect.width != 156 + notch.gap || !visible.contains(notch.detailRect)
            || notch.detailRect.size != CGSize(width: 600, height: 388) {
            errors.append("MacBook cutout geometry")
        }
        if !notch.insideHoverPath(CGPoint(x: 756, y: 942)) || notch.insideHoverPath(.zero)
            || notch.insideHoverPath(CGPoint(x: 1000, y: 960)) {
            errors.append("hover bridge")
        }
        let external = CGRect(x: -1920, y: -300, width: 1920, height: 1080)
        for style in DeckStyle.allCases {
            let panel = DeckLayout(frame: external, visible: external.insetBy(dx: 20, dy: 30), style: style)
            let expected = style == .line ? CGSize(width: 64, height: 6) : CGSize(width: 156, height: 32)
            if !external.contains(panel.detailRect) || panel.compactRect.midX != external.midX
                || panel.gap != 0 || !external.contains(panel.compactRect) || panel.compactRect.size != expected
                || !panel.insideCompact(CGPoint(x: panel.compactRect.midX, y: panel.compactRect.midY))
                || panel.insideCompact(panel.compactRect.origin) {
                errors.append("external display geometry: \(style)")
            }
            errors += hoverReentryChecks(panel, other: notch)
            let safe = DeckLayout(frame: main, visible: main, inset: 38, left: left, right: right, style: style)
            if safe.detailRect.maxY > visible.maxY ||
                (style != .automatic && (safe.compactRect.maxY > visible.maxY || safe.gap != 0)) {
                errors.append("auto-hidden menu bar: \(style)")
            }
        }
        errors += hoverReentryChecks(notch, other: DeckLayout(frame: main, visible: visible, style: .line))
        for size in [CGSize(width: 500, height: 300), CGSize(width: 360, height: 800)] {
            let small = CGRect(origin: CGPoint(x: -800, y: 1000), size: size)
            let available = small.insetBy(dx: 20, dy: 16)
            let rect = DeckLayout(frame: small, visible: available, style: .automatic).detailRect
            if !available.contains(rect) || abs(rect.height - rect.width * dashboard.height / dashboard.width) > 1 {
                errors.append("constrained display: \(size)")
            }
        }

        let frames = [main, external]
        let point = CGPoint(x: -5, y: 100)
        if DisplayPolicy.primary.indices(in: frames, pointer: point) != [0]
            || DisplayPolicy.pointer.indices(in: frames, pointer: point) != [1]
            || DisplayPolicy.all.indices(in: frames, pointer: point) != [0, 1]
            || !DisplayPolicy.pointer.indices(in: [], pointer: point).isEmpty
            || DisplayPolicy.stored(nil, legacyAll: true) != .all
            || DisplayPolicy.stored(nil, legacyAll: false) != .primary
            || DisplayPolicy.stored("pointer", legacyAll: true) != .pointer
            || HoverSpeed.allCases.map(\.rawValue) != [100, 200, 400] {
            errors.append("screen policy, preference migration or hover speed")
        }

        var progress: CGFloat = 0
        for i in 0..<100 {
            let expanding = i.isMultiple(of: 2)
            let motion = DeckTransition(from: progress, expanding: expanding, reduceMotion: false)
            let next = motion.progress(after: 0.025)
            let frame = notch.frame(at: next)
            if motion.progress(after: 0) != progress || (expanding ? next <= progress : next >= progress)
                || !(notch.detailRect.maxY...notch.compactRect.maxY).contains(frame.maxY)
                || abs(frame.midX - main.midX) > 1 || !main.contains(frame)
                || notch.frame(at: motion.progress(after: 1)) != (expanding ? notch.detailRect : notch.compactRect) {
                errors.append("interrupted animation at cycle \(i)")
                break
            }
            progress = next
        }
        if DeckTransition(from: progress, expanding: true, reduceMotion: true).progress(after: 0) != 1
            || DeckTransition(from: progress, expanding: false, reduceMotion: true).progress(after: 0) != 0 {
            errors.append("reduce motion")
        }

        let state = DeckState()
        let another = DeckState()
        errors += usageNavigationChecks()
        another.settingsSection = .about
        if state.settingsSection != .sources || another.settingsSection != .about ||
            DeckPage.allCases.map(\.menuTitle) != ["用量", "会话", "系统监控", "设置", "音乐", "中转", "计划", "天气", "通知", "设备电量"] {
            errors.append("settings independence or menu")
        }
        let day = state.plannerDate
        another.plannerSection = .todos
        another.plannerDate = .distantPast
        another.systemSection = .details
        if state.plannerSection != .events || state.plannerDate != day || state.systemSection != .overview ||
            DeckPage.allCases != [.usage, .sessions, .system, .settings, .music, .transfer, .planner, .weather, .notifications, .devices] ||
            DeckPage.navigationOrder != [.usage, .sessions, .system, .devices, .music, .transfer, .planner, .weather, .notifications, .settings] ||
            DeckPage.allCases.map(\.shortcutDigit).joined() != "1234567890" {
            errors.append("planner panel independence, toolbar or shortcut order")
        }
        var focus: [Bool] = []
        state.onPinChange = { [weak state] in focus.append(state?.wantsKeyboard == true) }
        state.expanded = true
        state.page = .system
        for page in DeckPage.navigationOrder {
            state.hoveredPage = page
            if state.hoveredPage != page || state.page != .system || another.hoveredPage != nil ||
                !focus.isEmpty || state.wantsKeyboard { errors.append("icon hover changed a page or stole focus") }
        }
        let pending = Date(timeIntervalSinceReferenceDate: 60)
        state.selectPage(requested: nil, latestWait: pending, reopening: false)
        if state.page != .system { errors.append("pending request interrupted active page") }
        if state.wantsKeyboard || !focus.isEmpty { errors.append("preview stole keyboard focus") }
        state.pinned = true
        state.pinned = false
        state.pinned = true
        state.expanded = false
        state.pinned = false
        if focus != [true, false, true, false] || state.wantsKeyboard || state.hoveredPage != nil {
            errors.append("pin focus or tooltip lifecycle")
        }
        state.selectPage(requested: nil, latestWait: pending, reopening: true)
        if state.page != .system { errors.append("pending request interrupted re-open") }
        state.selectPage(requested: nil, latestWait: pending, reopening: false)
        if state.page != .sessions { errors.append("missed pending request") }
        state.selectPage(requested: .settings, latestWait: pending, reopening: false)
        state.selectPage(requested: nil, latestWait: pending, reopening: false)
        if state.page != .settings { errors.append("repeated pending request") }
        return errors
    }

    @MainActor private static func usageNavigationChecks() -> [String] {
        let primary = DeckState(), external = DeckState()
        let fixture = DashboardModel()
        fixture.showUsagePreview(.codex)
        guard fixture.isUsagePreview, !fixture.isDemo, fixture.usageAgents == [.builtin(.codex)],
              fixture.windows(.codex).count == 1, fixture.windows(.codex).first?.remainingPercent == 78,
              fixture.quotas[.codex]?.dailyTokens.count == 7 else { return ["single Codex window or 7-day trend"] }
        fixture.showUsagePreview(.claude)
        guard fixture.usageAgents == [.builtin(.claude)] else { return ["single Claude window"] }
        fixture.showUsagePreview(.multiple)
        let pages = AgentPages(fixture.usageAgents, index: 1)
        guard pages.count == 2, pages.items.count == 1, case .custom(let last) = pages.items.first else {
            return ["missing custom usage page"]
        }
        primary.forInteraction()
        guard !primary.pinned else { return ["collapsed interaction took focus"] }
        primary.expanded = true
        primary.selectUsagePage(Int.max, count: pages.count)
        primary.selectUsageSettingsPage(1, count: 2)
        primary.addingAgent = true
        primary.selectPage(requested: .settings, latestWait: nil, reopening: false)
        primary.selectPage(requested: .usage, latestWait: nil, reopening: false)
        guard primary.usagePage == 1, primary.usageSettingsPage == 1, !primary.wantsKeyboard,
              external.usagePage == 0, external.usageSettingsPage == 0, !external.addingAgent else {
            return ["usage page travel, preview focus or per-display independence"]
        }
        primary.forInteraction()
        guard primary.wantsKeyboard, !external.wantsKeyboard else { return ["manual edit focus"] }
        // At four agents both the 2-column dashboard and the 3-row manager have two pages.
        let manual = CustomUsageAgent(name: "Orbit", remainingPercent: 0)
        guard fixture.saveCustom(manual, replacing: nil) == nil else { return ["manual fixture creation"] }
        primary.reconcileUsagePages(fixture.usageAgents)
        guard primary.usagePage == 1, primary.usageSettingsPage == 1 else { return ["valid second page reset"] }
        fixture.removeAgent(.custom(manual))
        primary.reconcileUsagePages(fixture.usageAgents)
        guard primary.usagePage == 1, primary.usageSettingsPage == 0 else { return ["settings page after removal"] }
        fixture.removeAgent(.builtin(.claude))
        primary.reconcileUsagePages(fixture.usageAgents)
        guard primary.usagePage == 0, primary.usageSettingsPage == 0 else { return ["built-in removal page bounds"] }
        AgentEditor.add(.claude, model: fixture, state: primary)
        guard fixture.usageAgents.count == 3, primary.usagePage == 0 else { return ["built-in add navigation"] }
        primary.selectUsagePage(1, count: 2)
        fixture.removeAgent(.custom(last))
        primary.reconcileUsagePages(fixture.usageAgents)
        guard primary.usagePage == 0 else { return ["custom removal page bounds"] }
        primary.selectUsageSettingsPage(Int.min, count: 0)
        fixture.showUsagePreview(.empty)
        guard primary.usagePage == 0, primary.usageSettingsPage == 0,
              AgentPages(fixture.usageAgents, index: 1).items.isEmpty else { return ["usage page bounds after removal"] }
        return []
    }

    private static func hoverReentryChecks(_ layout: DeckLayout, other: DeckLayout) -> [String] {
        let target = CGPoint(x: layout.compactRect.minX + 24, y: layout.compactRect.midY)
        let outside = CGPoint(x: layout.detailRect.minX - 20, y: layout.detailRect.minY)
        let detailOnly = CGPoint(x: layout.detailRect.midX, y: layout.detailRect.midY)
        var preview = PreviewHover(layout: layout)
        func resume(_ point: CGPoint, hover: Bool = true, passThrough: Bool = false, hidden: Bool = false,
                    blocked: Bool = false, current: DeckLayout? = nil) -> Bool {
            preview.shouldResume(at: point, in: current ?? layout, hover: hover, passThrough: passThrough,
                                 hidden: hidden, blocked: blocked)
        }
        for _ in 0..<3 {
            if preview.shouldClose(at: outside, blocked: false) { return ["premature hover close"] }
        }
        guard !resume(target), !preview.shouldClose(at: detailOnly, blocked: false),
              !preview.shouldClose(at: outside, blocked: true) else { return ["hover exit debounce"] }
        for tick in 1...4 {
            if preview.shouldClose(at: outside, blocked: false) != (tick == 4) { return ["hover exit threshold"] }
        }
        let closing = DeckTransition(from: 1, expanding: false, reduceMotion: false)
        let displayed = closing.progress(after: 0.06)
        guard !resume(outside), !resume(detailOnly), !resume(layout.compactRect.origin),
              !resume(target, hover: false), !resume(target, passThrough: true), !resume(target, hidden: true),
              !resume(target, blocked: true), !resume(target, current: other) else { return ["invalid hover reentry"] }
        guard resume(target) else { return ["missed compact reentry during automatic close"] }
        let opening = DeckTransition(from: displayed, expanding: true, reduceMotion: false)
        guard displayed > 0, displayed < 1, opening.progress(after: 0) == displayed,
              opening.progress(after: 0.02) > displayed else { return ["hover reversal jumped"] }
        return []
    }
}
