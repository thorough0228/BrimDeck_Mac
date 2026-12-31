import AppKit

/// Register before app.run(). Launch Services can deliver activation after didFinishLaunching.
@MainActor
private final class KeyboardCheckLaunch: NSObject {
    private var finished: ContinuousClock.Instant?
    private var changing = false
    private var lastChange = ContinuousClock.now
    private(set) var transitions = 0

    init(_ app: NSApplication) {
        super.init()
        for name in [NSApplication.didFinishLaunchingNotification, NSApplication.willBecomeActiveNotification,
                     NSApplication.didBecomeActiveNotification, NSApplication.willResignActiveNotification,
                     NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(record(_:)), name: name, object: app)
        }
    }

    @objc private func record(_ notification: Notification) {
        lastChange = .now
        if notification.name == NSApplication.didFinishLaunchingNotification {
            finished = lastChange
        } else {
            transitions += 1
            changing = notification.name == NSApplication.willBecomeActiveNotification ||
                       notification.name == NSApplication.willResignActiveNotification
        }
    }

    func baseline(_ app: NSApplication) async throws -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if let finished, app.isRunning, !changing, finished.duration(to: .now) >= .seconds(1),
               lastChange.duration(to: .now) >= .milliseconds(500) {
                return app.isActive
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw CheckFailure("AppKit launch did not settle (finished=\(finished != nil), active=\(app.isActive), transitions=\(transitions))")
    }
}

extension OfflineChecks {
    static func hoverSmoke() throws {
        // The existing usage fixture has no service startup path. Its panel
        // ignores all hardware clicks, including the controls in Settings.
        let model = DashboardModel()
        model.showUsagePreview(.multiple)
        try withKeyboardPreview(page: .usage, label: "Icon hover", usageFixture: model,
                                prepare: { _ in }) { window in
            guard window.isIgnoringMouse, model.isUsagePreview else { throw CheckFailure("Interactive hover test") }
            try await checkHovers(window)
            window.collapse()
        }
        print("PASS: ten local toolbar enters/exits, visible tracking bounds, no page changes, pin or keyboard focus, collapse")
    }

    static func navigationSmoke(waitForClick: Bool) throws {
        try withKeyboardPreview(page: .sessions, label: "Navigation", prepare: { _ in }) { window in
            try await checkHovers(window)
            try await window.checkNavigation(waitForClick: waitForClick)
        }
        print("PASS: ten nonactivating toolbar hovers, local Command-1…9 and Command-0, weather search focus, input, Return, simulated city and Esc")
    }

    static func withKeyboardPreview(page: DeckPage, label: String, usageFixture: DashboardModel? = nil,
                                    clickThrough: Bool = false,
                                    prepare: @escaping @MainActor (DashboardModel) throws -> Void,
                                    exercise: @escaping @MainActor (IslandWindow) async throws -> Void) throws {
        let launch = KeyboardCheckLaunch(NSApplication.shared)
        defer { NotificationCenter.default.removeObserver(launch) }
        try withEventLoop { app in
            try await runKeyboardCheck(app, launch: launch, page: page, label: label,
                                       usageFixture: usageFixture, clickThrough: clickThrough, prepare: prepare, exercise: exercise)
        }
    }

    private static func runKeyboardCheck(_ app: NSApplication, launch: KeyboardCheckLaunch, page: DeckPage,
                                         label: String, usageFixture: DashboardModel?, clickThrough: Bool,
                                         prepare: @MainActor (DashboardModel) throws -> Void,
                                         exercise: @MainActor (IslandWindow) async throws -> Void) async throws {
        guard let screen = NSScreen.screens.first else { throw CheckFailure("No display available") }
        let layout = DeckLayout(screen: screen, style: .automatic)
        let model = usageFixture ?? DashboardModel()
        // No live services or preferences, even if the test is interrupted by a click.
        if usageFixture == nil { model.isDemo = true }
        else if !model.isUsagePreview || model.isDemo { throw CheckFailure("Expected isolated usage fixture") }
        try prepare(model)
        let inside = CGPoint(x: layout.detailRect.midX, y: layout.detailRect.midY)
        let window = IslandWindow(model: model, layout: layout, interactive: usageFixture == nil && !clickThrough,
                                  pointer: { (inside, false) })
        defer { window.stop(); model.stop() }
        let activeBefore = try await launch.baseline(app)
        let baselineTransitions = launch.transitions
        guard !window.isVisible, !window.isKey, !window.acceptsKeyboard else {
            throw CheckFailure("\(label) window shown before launch baseline")
        }
        func waitForTransition(open: Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            func failure(_ reason: String) -> CheckFailure {
                CheckFailure("\(label) \(open ? "preview" : "Esc") \(reason) " +
                    "(visible=\(window.isVisible), expanded=\(window.state.expanded), pinned=\(window.state.pinned), " +
                    "settled=\(window.settled), detail=\(window.showingDetail), key=\(window.isKey), " +
                    "acceptsKeyboard=\(window.acceptsKeyboard), appActive=\(app.isActive), wasActive=\(activeBefore), " +
                    "activationChanges=\(launch.transitions - baselineTransitions), page=\(window.state.page.rawValue), frame=\(window.frame))")
            }
            while true {
                let isolated = usageFixture == nil ? model.isDemo : (model.isUsagePreview && !model.isDemo)
                guard isolated, window.isVisible else { throw failure("lost isolated window") }
                if page == .transfer && (!model.transfer.isDemo || model.transfer.monitoring) {
                    throw failure("lost transfer isolation")
                }
                if open {
                    guard window.state.expanded, window.state.page == page, !window.state.pinned,
                          !window.isKey, !window.acceptsKeyboard, app.isActive == activeBefore,
                          launch.transitions == baselineTransitions else {
                        throw failure("activated, took focus or left preview")
                    }
                }
                guard ContinuousClock.now < deadline else { throw failure("timed out") }
                if window.settled, window.state.expanded == open, window.showingDetail == open,
                   window.frame == (open ? layout.detailRect : layout.compactRect),
                   !window.state.pinned, !window.isKey, !window.acceptsKeyboard { return }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        window.configure(layout, hover: false, passThrough: false, hidden: false)
        window.expand(pinned: false, page: page)
        try await waitForTransition(open: true)
        try await exercise(window)
        try await waitForTransition(open: false)
    }
}

extension OfflineChecks {
    /// Exercise the same tracking views as the real icons. Posting global mouse
    /// events would move the user's pointer and require an accessibility grant.
    static func checkHovers(_ window: IslandWindow) async throws {
        let state = window.state
        let initialPage = state.page
        let active = NSApp.isActive
        guard let host = state.sheetHost, let content = host.contentView else { throw CheckFailure("Missing hover host") }
        typealias TrackingView = NavigationHoverArea.TrackingView
        @MainActor func icons(in view: NSView) -> [TrackingView] {
            if let view = view as? TrackingView { return [view] }
            return view.subviews.flatMap { icons(in: $0) }
        }
        window.flushDisplay()
        let items = icons(in: content).sorted { $0.convert($0.bounds, to: nil).midX < $1.convert($1.bounds, to: nil).midX }
        guard items.map(\.page) == DeckPage.navigationOrder else {
            throw CheckFailure("Toolbar tracking views or order: \(items.map(\.page))")
        }
        for view in items {
            let bounds = view.convert(view.bounds, to: nil)
            guard bounds.width > 0, bounds.height > 0, content.convert(content.bounds, to: nil).contains(bounds),
                  view.trackingAreas.contains(where: { $0.options.contains([.activeAlways, .mouseEnteredAndExited]) })
            else { throw CheckFailure("Missing or clipped hit area for \(view.page.rawValue) \(bounds)") }
            for type in [NSEvent.EventType.mouseEntered, .mouseExited] {
                guard let event = NSEvent.enterExitEvent(with: type, location: NSPoint(x: bounds.midX, y: bounds.midY),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.windowNumber,
                    context: nil, eventNumber: 1, trackingNumber: 0, userData: nil)
                else { throw CheckFailure("Could not synthesize local hover") }
                if type == .mouseEntered { view.mouseEntered(with: event) }
                else { view.mouseExited(with: event) }
                try await Task.sleep(for: .milliseconds(25))
                guard state.hoveredPage == (type == .mouseEntered ? view.page : nil), state.page == initialPage,
                      !window.isKey, !state.pinned, !window.acceptsKeyboard, NSApp.isActive == active else {
                    throw CheckFailure("Hover changed focus, page or tooltip on \(view.page.rawValue)")
                }
            }
        }
    }
}
