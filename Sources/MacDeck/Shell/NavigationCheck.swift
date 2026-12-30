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
    static func navigationSmoke(waitForClick: Bool) throws {
        try withKeyboardPreview(page: .sessions, label: "Navigation", prepare: { _ in }) { window in
            try await window.checkNavigation(waitForClick: waitForClick)
        }
        print("PASS: local Command-1...7, weather search focus, input, Return, simulated city and Esc")
    }

    static func withKeyboardPreview(page: DeckPage, label: String,
                                    prepare: @escaping @MainActor (DashboardModel) throws -> Void,
                                    exercise: @escaping @MainActor (IslandWindow) async throws -> Void) throws {
        let launch = KeyboardCheckLaunch(NSApplication.shared)
        defer { NotificationCenter.default.removeObserver(launch) }
        try withEventLoop { app in
            try await runKeyboardCheck(app, launch: launch, page: page, label: label,
                                       prepare: prepare, exercise: exercise)
        }
    }

    private static func runKeyboardCheck(_ app: NSApplication, launch: KeyboardCheckLaunch, page: DeckPage,
                                         label: String, prepare: @MainActor (DashboardModel) throws -> Void,
                                         exercise: @MainActor (IslandWindow) async throws -> Void) async throws {
        guard let screen = NSScreen.screens.first else { throw CheckFailure("No display available") }
        let layout = DeckLayout(screen: screen, style: .automatic)
        let model = DashboardModel()
        // No live services or preferences, even if the test is interrupted by a click.
        model.isDemo = true
        try prepare(model)
        let inside = CGPoint(x: layout.detailRect.midX, y: layout.detailRect.midY)
        let window = IslandWindow(model: model, layout: layout, pointer: { (inside, false) })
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
                guard model.isDemo, window.isVisible else { throw failure("lost demo window") }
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
