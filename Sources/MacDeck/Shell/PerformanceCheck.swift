import AppKit
import QuartzCore

/// Only the benchmark subscribes to a display link, and only during transitions.
@MainActor
final class PerformanceCheck: NSObject {
    private let window: IslandWindow
    private let layout: DeckLayout
    private var waiting: CheckedContinuation<Void, Error>?
    private var flushed = false
    private var deadline = ContinuousClock.now

    init(window: IslandWindow, layout: DeckLayout) {
        self.window = window
        self.layout = layout
    }

    nonisolated static func duration(_ values: ArraySlice<String>) -> Int? {
        if values.isEmpty { return 600 }
        guard values.count == 1, let raw = values.first, let seconds = Int(raw),
              (10...600).contains(seconds) else { return nil }
        return seconds
    }

    nonisolated static func median(_ values: [Double]) -> Double {
        let ordered = values.sorted()
        guard !ordered.isEmpty else { return .nan }
        return (ordered[(ordered.count - 1) / 2] + ordered[ordered.count / 2]) / 2
    }

    // Do not infer completion from the configured animation duration. Wait for the
    // final host, frame and opacity, flush AppKit/CA, then recheck on the next refresh.
    @objc private func frameTick(_ sender: CADisplayLink) {
        guard let waiting else { return }
        let open = window.state.expanded
        guard window.isVisible, !window.isKey, !window.acceptsKeyboard, window.isIgnoringMouse,
              ContinuousClock.now < deadline else {
            self.waiting = nil
            waiting.resume(throwing: CheckFailure("Unstable or activating benchmark window"))
            return
        }
        guard window.settled, window.frame == (open ? layout.detailRect : layout.compactRect) else {
            flushed = false
            return
        }
        if !flushed {
            window.flushDisplay()
            flushed = true
            return
        }
        self.waiting = nil
        waiting.resume()
    }

    private func settle() async throws {
        flushed = false
        deadline = .now.advanced(by: .seconds(5))
        let timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self, let waiting = self.waiting else { return }
            self.waiting = nil
            waiting.resume(throwing: CheckFailure("No display refresh within five seconds"))
        }
        defer { timeout.cancel() }
        try await withCheckedThrowingContinuation { waiting = $0 }
    }

    private func transitions(on screen: NSScreen, rounds: Int, label: String) async throws {
        let link = screen.displayLink(target: self, selector: #selector(frameTick(_:)))
        link.add(to: .main, forMode: .common)
        defer { link.invalidate() }
        var all: [Double] = []
        var pages: [DeckPage: [Double]] = [:]
        for round in 0...rounds {
            for page in DeckPage.allCases {
                let begin = ProcessInfo.processInfo.systemUptime
                window.expand(pinned: false, page: page)
                try await settle()
                let ms = 1000 * (ProcessInfo.processInfo.systemUptime - begin)
                guard window.state.page == page, window.state.expanded else { throw CheckFailure("Wrong benchmark page") }
                if round > 0 {
                    all.append(ms)
                    pages[page, default: []].append(ms)
                }
                window.collapse()
                try await settle()
            }
        }
        for page in DeckPage.allCases {
            let values = pages[page] ?? []
            guard values.count == rounds else { throw CheckFailure("Missing latency sample") }
            print(Self.summary(label + " " + page.rawValue, values))
        }
        print(Self.summary(label + " all", all))
        fflush(stdout)
    }

    private static func summary(_ label: String, _ values: [Double]) -> String {
        let stats = String(format: "n=%d median=%.2f ms max=%.2f ms", values.count, median(values), values.max() ?? .nan)
        return label + " " + stats
    }

    private static func processUsage() throws -> (cpu: Double, rss: Double) {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw CheckFailure("getrusage failed") }
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw CheckFailure("RSS unavailable") }
        return (seconds(usage.ru_utime) + seconds(usage.ru_stime), Double(info.resident_size) / 1_048_576)
    }

    static func run(_ app: NSApplication, seconds: Int) async throws {
        guard let screen = NSScreen.screens.first else { throw CheckFailure("No display") }
        let layout = DeckLayout(screen: screen, style: .automatic)
        let model = DashboardModel()
        model.isDemo = true
        guard model.isDemo, model.agenda.isDemo, model.weather.isDemo, model.inbox.isDemo,
              model.music.isDemo, model.transfer.isDemo, model.power.isDemo else { throw CheckFailure("Demo unavailable") }
        model.start()
        let systemReduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var reduce = systemReduced
        let inside = CGPoint(x: layout.detailRect.midX, y: layout.detailRect.midY)
        let window = IslandWindow(model: model, layout: layout, interactive: false,
                                  reduceMotion: { reduce }, pointer: { (inside, false) })
        window.visibilityChanged = { [weak window] in model.setVisible(window?.state.expanded == true) }
        defer { window.stop(); model.stop() }
        window.configure(layout, hover: false, passThrough: true, hidden: false)
        let probe = PerformanceCheck(window: window, layout: layout)
        print("Demo, one visible click-through panel, no external sampling or helper processes.")
        print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), scale \(screen.backingScaleFactor), max \(screen.maximumFramesPerSecond) Hz")
        print("Per mode: warm up all seven pages once. Timed from expand through stable refresh after display flush.")
        if systemReduced {
            print("System Reduce Motion enabled. Normal motion unavailable under this setting.")
        } else {
            try await probe.transitions(on: screen, rounds: 3, label: "normal")
        }
        reduce = true
        try await probe.transitions(on: screen, rounds: 3, label: "reduced")
        // The display link has been invalidated. Leave the model, compact view and event loop running.
        try await Task.sleep(for: .seconds(1))
        print("Collapsed idle measurement starting, requested \(seconds) seconds of awake time.")
        fflush(stdout)
        let start = try processUsage()
        let t0 = ProcessInfo.processInfo.systemUptime
        try await Task.sleep(for: .seconds(seconds), clock: .suspending)
        let elapsed = ProcessInfo.processInfo.systemUptime - t0
        let end = try processUsage()
        guard elapsed >= Double(seconds), window.settled, !window.state.expanded, window.isVisible,
              window.frame == layout.compactRect, !window.isKey, !window.acceptsKeyboard, model.isDemo else {
            throw CheckFailure("Collapsed measurement interrupted")
        }
        let cpu = (end.cpu - start.cpu) / elapsed * 100
        print(String(format: "Collapsed %.3f s, process CPU %.4f%% of one core, RSS start %.2f MiB end %.2f MiB",
                     elapsed, cpu, start.rss, end.rss))
        guard cpu >= 0, cpu < 1 else { throw CheckFailure("Collapsed CPU outside [0, 1)%") }
        print("PASS: measured idle CPU below 1%")
    }
}
