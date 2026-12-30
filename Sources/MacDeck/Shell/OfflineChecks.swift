import AppKit
import Combine
import SwiftUI

struct CheckFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

/// Offline entry points. No live sources, shortcuts or status item.
@MainActor
enum OfflineChecks {
    static func preview(at directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let state = DeckState()
        let model = DashboardModel()
        state.expanded = true

        func write<V: View>(_ view: V, name: String) throws {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.cgImage,
                let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw CheckFailure("Cannot render \(name)") }
            try data.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
        }

        try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard), name: "offline")
        for page in [DeckPage.settings, .sessions, .music, .transfer, .today] {
            state.page = page
            try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard),
                      name: "offline-" + page.rawValue)
        }
        func writeSettings(prefix: String) throws {
            state.page = .settings
            for (section, name) in [(SettingsSection.features, "features"), (.about, "about")] {
                state.settingsSection = section
                try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard), name: prefix + name)
            }
            state.settingsSection = .sources
        }
        try writeSettings(prefix: "offline-")
        func writeTodaySections(prefix: String) throws {
            state.page = .today
            for (section, name) in [(TodaySection.weather, "weather"), (.notifications, "notifications")] {
                state.todaySection = section
                try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard), name: prefix + name)
            }
            state.todaySection = .calendar
        }
        try writeTodaySections(prefix: "offline-")
        guard !model.agenda.connected, !model.agenda.isLoading, model.agenda.events.isEmpty,
              model.weather.report == nil, !model.weather.isLoading, !model.inbox.systemEnabled else {
            throw CheckFailure("Unexpected live Today services")
        }
        let unstarted = DashboardModel()
        let devices = DeckState()
        devices.expanded = true
        devices.page = .system
        devices.systemSection = .devices
        try write(DetailSurface(model: unstarted, state: devices, size: DeckLayout.dashboard), name: "offline-devices")
        guard !unstarted.power.isDemo, !unstarted.power.isLoading, unstarted.power.devices.isEmpty,
              unstarted.power.updatedAt == nil else { throw CheckFailure("Device preview unexpectedly refreshed") }

        model.isDemo = true
        model.transfer.section = .clipboard
        for page in DeckPage.allCases {
            state.page = page
            try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard), name: page.rawValue)
        }
        guard model.agenda.isDemo, !model.agenda.events.isEmpty, model.weather.isDemo, model.weather.report != nil,
              model.inbox.isDemo, !model.inbox.items.isEmpty else { throw CheckFailure("Missing Today fixtures") }
        try writeSettings(prefix: "settings-")
        try writeTodaySections(prefix: "today-")
        guard model.power.isDemo, !model.power.devices.isEmpty else { throw CheckFailure("Missing device demo") }
        state.page = .system
        state.systemSection = .details
        try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard), name: "system-details")
        state.systemSection = .devices
        try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard), name: "system-devices")
        state.systemSection = .overview
        state.page = .transfer
        model.transfer.section = .files
        try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard), name: "transfer-files")
        model.transfer.section = .clipboard
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let rect = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let capsule = DeckLayout(frame: frame, visible: rect, style: .capsule)
        let notch = DeckLayout(frame: frame, visible: rect, inset: 38,
            left: CGRect(x: 0, y: 944, width: 660, height: 38),
            right: CGRect(x: 852, y: 944, width: 660, height: 38), style: .automatic)
        try write(CompactSurface(model: model, layout: capsule), name: "compact")
        try write(CompactSurface(model: model, layout: notch), name: "notch")
        model.showPartialPreview()
        state.page = .usage
        try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard), name: "partial")
        state.page = .settings
        try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard), name: "partial-settings")
        state.page = .music
        guard model.music.isDemo, model.music.isPlaying else { throw CheckFailure("Missing music demo") }
        model.music.togglePlayback()
        guard !model.music.isPlaying else { throw CheckFailure("Music demo did not pause") }
        try write(DetailSurface(model: model, state: state, size: DeckLayout.dashboard), name: "music-paused")
        print("PASS: offline PNG previews in \(directory.path)")
    }

    static func todaySmoke() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard let screen = NSScreen.screens.first else { throw CheckFailure("No display available") }
        let activeBefore = app.isActive
        let layout = DeckLayout(screen: screen, style: .automatic)
        let model = DashboardModel()
        model.isDemo = true
        let agenda = model.agenda, inbox = model.inbox
        guard agenda.isDemo, model.weather.isDemo, inbox.isDemo else { throw CheckFailure("Today demo unavailable") }
        // All three services must already be in demo before start() and remain isolated through stop().
        model.start()
        let inside = CGPoint(x: layout.detailRect.midX, y: layout.detailRect.midY)
        let window = IslandWindow(model: model, layout: layout, interactive: false, pointer: { (inside, false) })
        window.visibilityChanged = { [weak window] in model.setVisible(window?.state.expanded == true) }
        defer { window.stop(); model.stop() }
        func observe(_ section: TodaySection?, for seconds: TimeInterval) throws {
            let end = Date().addingTimeInterval(seconds)
            repeat {
                RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.025)))
                guard window.isVisible, window.isIgnoringMouse, !window.isKey, !window.acceptsKeyboard,
                      app.isActive == activeBefore, model.isDemo, agenda.isDemo, !agenda.isLoading,
                      model.weather.isDemo, inbox.isDemo else {
                    throw CheckFailure("Today demo lost isolation or took focus")
                }
            } while Date() < end
            if let section {
                guard window.showingDetail, window.state.expanded, window.frame == layout.detailRect,
                      window.state.page == .today, window.state.todaySection == section else {
                    throw CheckFailure("Today did not show \(section)")
                }
            } else if window.state.expanded || window.showingDetail || window.frame != layout.compactRect {
                throw CheckFailure("Today did not collapse")
            }
        }
        window.configure(layout, hover: false, passThrough: true, hidden: false)
        window.expand(pinned: false, page: .today)
        try observe(.calendar, for: 0.4)
        let calendar = Calendar(identifier: .gregorian)
        let today = agenda.selectedDate
        guard !agenda.events(on: today).isEmpty, let month = calendar.dateInterval(of: .month, for: today),
              let nextDay = calendar.date(byAdding: .day, value: 1, to: month.start) else {
            throw CheckFailure("Missing demo agenda")
        }
        let otherDay = month.start == today ? nextDay : month.start
        agenda.select(otherDay)
        try observe(.calendar, for: 0.12)
        guard agenda.selectedDate == otherDay else { throw CheckFailure("Agenda date selection") }
        agenda.moveMonth(1)
        try observe(.calendar, for: 0.18)
        guard calendar.isDate(agenda.selectedDate, equalTo: month.end, toGranularity: .month) else {
            throw CheckFailure("Agenda month navigation")
        }
        agenda.goToday()
        guard agenda.selectedDate == today else { throw CheckFailure("Agenda return to today") }
        window.state.todaySection = .weather
        try observe(.weather, for: 0.3)
        guard model.weather.report?.days.count == 5 else { throw CheckFailure("Missing demo forecast") }
        window.state.todaySection = .notifications
        try observe(.notifications, for: 0.3)
        let before = inbox.unreadCount
        guard let item = inbox.items.first(where: { !$0.isRead }) else { throw CheckFailure("Missing unread demo item") }
        inbox.markRead(item.id)
        try observe(.notifications, for: 0.15)
        guard inbox.unreadCount == before - 1, inbox.items.contains(where: { $0.id == item.id && $0.isRead }) else {
            throw CheckFailure("Inbox read state")
        }
        window.collapse()
        try observe(nil, for: 0.3)
        print("PASS: nonactivating Today preview, calendar navigation, forecast, mark read and collapse")
    }

    static func systemSmoke() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard let screen = NSScreen.screens.first else { throw CheckFailure("No display available") }
        let activeBefore = app.isActive
        let layout = DeckLayout(screen: screen, style: .automatic)
        let model = DashboardModel()
        model.isDemo = true
        guard model.power.isDemo, !model.power.devices.isEmpty, model.history.last?.gpu != nil else {
            throw CheckFailure("Missing system demo")
        }
        // Start only after enabling fixtures. Click-through prevents leaving demo during the test.
        model.start()
        let inside = CGPoint(x: layout.detailRect.midX, y: layout.detailRect.midY)
        let window = IslandWindow(model: model, layout: layout, interactive: false, pointer: { (inside, false) })
        window.visibilityChanged = { [weak window] in model.setVisible(window?.state.expanded == true) }
        defer { window.stop(); model.stop() }
        func observe(_ seconds: TimeInterval) throws {
            let end = Date().addingTimeInterval(seconds)
            repeat {
                RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.025)))
                guard window.isVisible, window.isIgnoringMouse, !window.isKey, !window.acceptsKeyboard,
                      app.isActive == activeBefore, model.isDemo, model.power.isDemo, !model.power.isLoading else {
                    throw CheckFailure("System demo lost isolation or took focus")
                }
            } while Date() < end
        }
        window.configure(layout, hover: false, passThrough: true, hidden: false)
        window.expand(pinned: false, page: .system)
        for section in [SystemSection.overview, .details, .devices] {
            if section != .overview { window.state.systemSection = section }
            try observe(0.4)
            guard window.showingDetail, window.state.expanded, window.frame == layout.detailRect,
                  window.state.page == .system, window.state.systemSection == section,
                  !model.power.devices.isEmpty, model.history.last?.gpu != nil else {
                throw CheckFailure("System demo did not show \(section)")
            }
        }
        window.collapse()
        try observe(0.3)
        guard !window.state.expanded, !window.showingDetail, window.frame == layout.compactRect else {
            throw CheckFailure("System demo did not collapse")
        }
        print("PASS: nonactivating demo window, system overview, details, devices and collapse")
    }

    static func transferSmoke(waitForClick: Bool) throws {
        try withKeyboardPreview(page: .transfer, label: "Transfer", prepare: { model in
            let errors = NativeTransferChecks.privateBoardTest() + DashboardModel.transferBoardTest()
            guard errors.isEmpty else { throw CheckFailure(errors.joined(separator: ", ")) }
            model.transfer.section = .clipboard
            guard model.transfer.isDemo, !model.transfer.clips.isEmpty else { throw CheckFailure("Missing demo clips") }
        }) { window in
            try await window.checkDemoSearch(waitForClick: waitForClick)
        }
        print("PASS: temporary setup marker, nonactivating transfer preview, search field input, Esc and focus release")
    }

    static func withEventLoop(_ check: @escaping @MainActor (NSApplication) async throws -> Void) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // AppKit delivers key-window changes and local input through NSApplication's
        // event pump. Spinning a Foundation run loop alone leaves those events queued.
        var result: Result<Void, Error>?
        Task { @MainActor in
            do {
                try await check(app)
                result = .success(())
            } catch {
                result = .failure(error)
            }
            app.stop(nil)
            if let wake = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                subtype: 0, data1: 0, data2: 0) {
                app.postEvent(wake, atStart: true)
            }
        }
        app.run()
        guard let result else { throw CheckFailure("AppKit event loop ended early") }
        try result.get()
    }

    static func musicSmoke() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard let screen = NSScreen.screens.first else { throw CheckFailure("No display available") }
        let activeBefore = app.isActive
        let layout = DeckLayout(screen: screen, style: .automatic)
        let model = DashboardModel()
        model.isDemo = true
        let music = model.music
        guard model.isDemo, music.isDemo, music.isPlaying else { throw CheckFailure("Music demo unavailable") }
        // Demo must precede start() to bypass persisted sources. Keep the window click-through
        // so even a click on "退出演示" cannot enable live services during the check.
        model.start()
        let inside = CGPoint(x: layout.detailRect.midX, y: layout.detailRect.midY)
        let window = IslandWindow(model: model, layout: layout, interactive: false, pointer: { (inside, false) })
        window.visibilityChanged = { [weak window] in model.setVisible(window?.state.expanded == true) }
        defer {
            window.stop()
            model.stop()
        }
        func observe(_ seconds: TimeInterval) throws {
            let end = Date().addingTimeInterval(seconds)
            repeat {
                RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.025)))
                guard window.isVisible, window.isIgnoringMouse, !window.isKey, !window.acceptsKeyboard,
                      app.isActive == activeBefore, model.isDemo, music.isDemo else {
                    throw CheckFailure("Music preview lost isolation or took focus")
                }
            } while Date() < end
        }

        window.configure(layout, hover: false, passThrough: true, hidden: false)
        window.expand(pinned: false, page: .music)
        try observe(0.35)
        guard window.state.page == .music, window.state.expanded, window.frame == layout.detailRect else {
            throw CheckFailure("Music page did not open")
        }
        let start = music.position
        let initialLevels = music.levelHistory
        try observe(0.55)
        guard music.isPlaying, music.position > start, !music.levelHistory.isEmpty,
              music.levelHistory != initialLevels, music.levelHistory.allSatisfy({ (0...1).contains($0) }) else {
            throw CheckFailure("Visible music demo did not advance progress and levels")
        }
        music.togglePlayback()
        let paused = music.position
        let lyric = music.lyricIndex
        try observe(0.30)
        guard !music.isPlaying, music.position == paused, let lyric else { throw CheckFailure("Pause or lyrics") }
        music.seek(52)
        try observe(0.12)
        guard music.position == 52, music.lyricIndex == 2, music.lyricIndex != lyric else {
            throw CheckFailure("Seek did not change the current lyric")
        }
        music.togglePlayback()
        try observe(0.35)
        guard music.isPlaying, music.position > 52 else { throw CheckFailure("Demo did not resume") }
        window.collapse()
        try observe(0.25)
        let closed = music.position
        let levels = music.levelHistory
        var updates = 0
        let observer = music.objectWillChange.sink { updates += 1 }
        defer { observer.cancel() }
        try observe(0.60)
        guard !window.state.expanded, window.frame == layout.compactRect, music.isPlaying,
              music.position == closed, music.levelHistory == levels, updates == 0 else {
            throw CheckFailure("Collapsed music demo continued updating (\(updates) changes)")
        }
        print("PASS: nonactivating music preview, progress, levels, pause, lyric seek, resume, 0 changes in 0.60 s collapsed")
    }

    static func smoke() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard let screen = NSScreen.screens.first else { throw CheckFailure("No display available") }
        let layout = DeckLayout(screen: screen, style: .automatic)
        let model = DashboardModel()
        model.isDemo = true
        let outside = CGPoint(x: layout.detailRect.minX - 20, y: layout.detailRect.minY)
        var pointer = outside
        let window = IslandWindow(model: model, layout: layout, pointer: { (pointer, false) })
        defer { window.stop() }
        let activeBefore = app.isActive
        window.configure(layout, hover: false, passThrough: false, hidden: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.10))
        guard window.isVisible, window.frame.equalTo(layout.compactRect),
              !window.isKey, !window.acceptsKeyboard, !window.isIgnoringMouse else {
            throw CheckFailure("Initial panel: \(window.frame)")
        }
        window.expand(pinned: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.27))
        guard window.frame.equalTo(layout.detailRect), window.state.expanded, !window.isKey, !window.acceptsKeyboard,
              app.isActive == activeBefore else { throw CheckFailure("Nonactivating preview: \(window.frame)") }
        window.collapse()
        RunLoop.main.run(until: Date().addingTimeInterval(0.20))
        guard !window.state.expanded, window.frame.equalTo(layout.compactRect) else {
            throw CheckFailure("Closing transition: \(window.frame)")
        }
        // Reverse a closing transition and let all previous completion deadlines pass.
        window.expand(pinned: false, page: .settings)
        RunLoop.main.run(until: Date().addingTimeInterval(0.09))
        window.collapse()
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        window.expand(pinned: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.27))
        guard window.state.expanded, window.state.page == .settings, window.frame.equalTo(layout.detailRect),
              !window.acceptsKeyboard, !window.isKey, !window.isIgnoringMouse, app.isActive == activeBefore else {
            throw CheckFailure("Interrupted close: \(window.frame)")
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Leave the existing settings preview naturally. Return only by changing the
            // simulated pointer after the first shrinking frame, without calling expand.
            window.configure(layout, hover: true, passThrough: false, hidden: false)
            let deadline = Date().addingTimeInterval(1.5)
            while (window.state.expanded || window.frame == layout.detailRect) && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
            guard !window.state.expanded, window.isIgnoringMouse, window.frame != layout.compactRect else {
                throw CheckFailure("Expected an in-flight hover close")
            }
            pointer = CGPoint(x: layout.compactRect.minX + 24, y: layout.compactRect.midY)
            RunLoop.main.run(until: Date().addingTimeInterval(0.30))
            guard window.state.expanded, window.state.page == .settings, window.frame == layout.detailRect,
                  !window.state.pinned, !window.isIgnoringMouse, !window.acceptsKeyboard, !window.isKey,
                  app.isActive == activeBefore else { throw CheckFailure("Natural hover reentry") }
            window.state.onClose()
            RunLoop.main.run(until: Date().addingTimeInterval(0.40))
            guard !window.state.expanded, window.frame == layout.compactRect else {
                throw CheckFailure("Explicit close reopened under stationary pointer")
            }
            pointer = outside
            print("PASS: simulated pointer exit, mid-close reentry and explicit close")
        } else {
            window.collapse(immediate: true)
            print("SKIP: mid-close reentry (Reduce Motion)")
        }
        // Stress rapid state changes without asking the foreground app to resign.
        for _ in 0..<50 {
            window.expand(pinned: false)
            window.collapse(immediate: true)
            guard !window.isKey, !window.acceptsKeyboard, app.isActive == activeBefore,
                  window.frame.equalTo(layout.compactRect), !window.isIgnoringMouse else {
                throw CheckFailure("Repeated hover cycle")
            }
        }
        window.configure(layout, hover: true, passThrough: true, hidden: false)
        guard window.isIgnoringMouse else { throw CheckFailure("Click-through") }
        window.expand(pinned: false)
        window.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        guard !window.isVisible, !window.state.expanded, !window.acceptsKeyboard else {
            throw CheckFailure("Hide during expansion")
        }
        window.configure(layout, hover: true, passThrough: true, hidden: false)
        guard window.isVisible, window.isIgnoringMouse, window.frame.equalTo(layout.compactRect) else {
            throw CheckFailure("Restore after hide")
        }
        // A short offline diagnostic, not a measurement of enabled integrations.
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let uptime = ProcessInfo.processInfo.systemUptime
        let cpu = clock()
        RunLoop.main.run(until: Date().addingTimeInterval(10))
        let duration = ProcessInfo.processInfo.systemUptime - uptime
        let percent = 100 * Double(clock() - cpu) / Double(CLOCKS_PER_SEC) / duration
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        let rss = result == KERN_SUCCESS ? String(format: "%.1f MiB", Double(info.resident_size) / 1_048_576) : "n/a"
        print(String(format: "Offline collapsed, %.2f s, %.3f%% CPU (one core), RSS %@", duration, percent, rss))
        window.stop()
        guard !window.isVisible else { throw CheckFailure("Hiding") }
        print("PASS: compact, nonactivating expansion, interrupted close, 50 cycles, click-through, hiding and restore")
    }
}
