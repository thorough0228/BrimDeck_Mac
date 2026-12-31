import AppKit
import ApplicationServices

/// The Mac client has a native Controls menu but no music scripting dictionary.
/// Never launch the app, inspect its windows or send a keyboard event.
enum NeteasePlayer {
    private static let worker = Worker()

    static func perform(_ command: PlayerCommand, pid: pid_t) async throws -> PlayerSnapshot {
        try Task.checkCancellation()
        guard pid > 0, pid != getpid() else { throw PlayerFailure.closed }
        if case .seek = command { throw PlayerFailure.unsupported }
        return try await worker.run(command, pid: pid, deadline: .now.advanced(by: .seconds(2)))
    }

    // Isolate synchronous AX messaging from the main actor and serialize reads with commands.
    private actor Worker {
        func run(_ command: PlayerCommand, pid: pid_t, deadline: ContinuousClock.Instant) throws -> PlayerSnapshot {
            try Task.checkCancellation()
            guard let app = NSRunningApplication(processIdentifier: pid) else { throw PlayerFailure.closed }
            let target = Target(pid: pid, app: app, deadline: deadline)
            try target.validate()
            guard AXIsProcessTrusted() else { throw PlayerFailure.accessibilityDenied }
            var menu = try target.read()
            if command != .read {
                guard let index = menu.controls.index(for: command) else { throw PlayerFailure.unsupported }
                let previous = menu.controls.mode
                try target.press(menu.elements[index], expected: menu.controls.items[index])
                menu = try target.read()
                if command == .cycleMode {
                    // Shuffle and repeat are independent menu switches. On leaving
                    // shuffle, clear any surviving repeat state, verifying each read.
                    if previous == .shuffle, let current = menu.controls.mode,
                       current != .shuffle, current != .off,
                       let off = menu.controls.unique([.off]) {
                        try target.press(menu.elements[off], expected: menu.controls.items[off])
                        menu = try target.read()
                    }
                    guard menu.controls.mode != nil, menu.controls.mode != previous else {
                        throw PlayerFailure.unsupported
                    }
                }
            }
            try target.validate()
            return try menu.controls.snapshot(pid: pid)
        }
    }

    /// Match complete labels, never a substring or an item at a fixed offset.
    struct Controls {
        struct Item: Equatable {
            let name: String
            let enabled: Bool
            var checked: Bool? = nil
            var inRepeatMenu = false
        }

        enum Action {
            case play, pause, toggle, previous, next, louder, quieter, shuffle, off, one, all
            init?(_ name: String) {
                switch name {
                case "播放", "Play": self = .play
                case "暂停", "Pause": self = .pause
                case "播放/暂停", "Play/Pause": self = .toggle
                case "上一个", "上一首", "Previous", "Previous Track": self = .previous
                case "下一个", "下一首", "Next", "Next Track": self = .next
                case "升高音量", "Volume Up", "Increase Volume": self = .louder
                case "降低音量", "Volume Down", "Decrease Volume": self = .quieter
                case "随机播放", "Shuffle": self = .shuffle
                case "关", "Off": self = .off
                case "单曲", "One": self = .one
                case "全部", "All": self = .all
                default: return nil
                }
            }
        }

        let items: [Item]

        func unique(_ actions: [Action]) -> Int? {
            let indices = items.indices.filter { i in
                guard let action = Action(items[i].name) else { return false }
                guard items[i].inRepeatMenu == [.off, .one, .all].contains(action) else { return false }
                return actions.contains(action)
            }
            guard indices.count == 1, let index = indices.first, items[index].enabled else { return nil }
            return index
        }

        var canSkip: Bool { unique([.previous]) != nil && unique([.next]) != nil }

        enum Mode: String {
            case off = "顺序播放", one = "单曲循环", all = "列表循环", shuffle = "随机播放"
        }

        var mode: Mode? {
            guard let shuffle = unique([.shuffle]), let random = items[shuffle].checked else { return nil }
            if random { return .shuffle }
            guard let off = unique([.off]), let one = unique([.one]), let all = unique([.all]) else { return nil }
            switch (items[off].checked, items[one].checked, items[all].checked) {
            case (true, false, false): return .off
            case (false, true, false): return .one
            case (false, false, true): return .all
            default: return nil
            }
        }

        func index(for command: PlayerCommand) -> Int? {
            switch command {
            case .read, .seek: nil
            case .volumeUp: unique([.louder])
            case .volumeDown: unique([.quieter])
            case .cycleMode:
                switch mode {
                case .off: unique([.all])
                case .all: unique([.one])
                case .one, .shuffle: unique([.shuffle])
                case nil: nil
                }
            case .toggle: unique([.play, .pause, .toggle])
            case .previous: canSkip ? unique([.previous]) : nil
            case .next: canSkip ? unique([.next]) : nil
            }
        }

        func snapshot(pid: pid_t) throws -> PlayerSnapshot {
            let action = index(for: .toggle).flatMap { Action(items[$0].name) }
            guard action != nil || canSkip else { throw PlayerFailure.neteaseUnavailable }
            // A combined Play/Pause label does not identify the playback state.
            var value = PlayerSnapshot(pid: pid, position: -1, playing: action == .pause)
            value.canToggle = action != nil
            value.canSkip = canSkip
            value.playbackKnown = action == .play || action == .pause
            value.canAdjustVolume = unique([.louder]) != nil || unique([.quieter]) != nil
            value.playbackMode = mode?.rawValue
            value.canChangeMode = index(for: .cycleMode) != nil
            return value
        }
    }

    private struct Target {
        let pid: pid_t
        let app: NSRunningApplication
        let deadline: ContinuousClock.Instant

        func validate() throws {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw PlayerFailure.timeout }
            guard !app.isTerminated, app.isFinishedLaunching, app.processIdentifier == pid,
                  app.bundleIdentifier == MediaSource.netease.bundleID,
                  let current = NSRunningApplication(processIdentifier: pid), current == app,
                  current.bundleIdentifier == app.bundleIdentifier else { throw PlayerFailure.closed }
        }

        private func check(_ error: AXError) throws {
            switch error {
            case .success: return
            case .apiDisabled: throw PlayerFailure.accessibilityDenied
            case .cannotComplete: throw PlayerFailure.timeout
            default: throw PlayerFailure.neteaseUnavailable
            }
        }

        // Set timeouts only on these handles. The system-wide AX object is never used.
        private func prepare(_ element: AXUIElement) throws {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw PlayerFailure.timeout }
            var owner: pid_t = 0
            try check(AXUIElementGetPid(element, &owner))
            guard owner == pid else { throw PlayerFailure.closed }
            try check(AXUIElementSetMessagingTimeout(element, 0.25))
        }

        private func attribute(_ key: String, of element: AXUIElement) throws -> CFTypeRef? {
            try prepare(element)
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(element, key as CFString, &value)
            if status == .noValue || status == .attributeUnsupported { return nil }
            try check(status)
            return value
        }

        private func children(_ parent: AXUIElement, limit: Int) throws -> [AXUIElement] {
            try prepare(parent)
            var list: CFArray?
            try check(AXUIElementCopyAttributeValues(parent, kAXChildrenAttribute as CFString, 0, limit + 1, &list))
            guard let values = list as? [AXUIElement], values.count <= limit,
                  values.allSatisfy({ CFGetTypeID($0) == AXUIElementGetTypeID() }) else {
                throw PlayerFailure.neteaseUnavailable
            }
            return values
        }

        private func mark(_ element: AXUIElement) throws -> Bool? {
            try prepare(element)
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(element, kAXMenuItemMarkCharAttribute as CFString, &value)
            if status == .noValue { return false }
            guard status == .success, let mark = value as? String else { return nil }
            switch mark {
            case "": return false
            case "✓", "✔", "•", "●": return true
            default: return nil
            }
        }

        private func item(_ element: AXUIElement, nested: Bool = false) throws -> Controls.Item? {
            guard let name = try attribute(kAXTitleAttribute, of: element) as? String,
                  let action = Controls.Action(name), nested == [.off, .one, .all].contains(action),
                  try attribute(kAXRoleAttribute, of: element) as? String == kAXMenuItemRole else { return nil }
            guard try attribute(kAXEnabledAttribute, of: element) as? Bool == true else {
                return Controls.Item(name: name, enabled: false, inRepeatMenu: nested)
            }
            try prepare(element)
            var names: CFArray?
            try check(AXUIElementCopyActionNames(element, &names))
            let checked = nested || action == .shuffle ? try mark(element) : nil
            return Controls.Item(name: name, enabled: (names as? [String])?.contains(kAXPressAction) == true,
                                 checked: checked, inRepeatMenu: nested)
        }

        func read() throws -> (controls: Controls, elements: [AXUIElement]) {
            try validate()
            let root = AXUIElementCreateApplication(pid)
            guard let value = try attribute(kAXMenuBarAttribute, of: root),
                  CFGetTypeID(value) == AXUIElementGetTypeID() else { throw PlayerFailure.neteaseUnavailable }
            let bar = value as! AXUIElement
            let headers = try children(bar, limit: 24).filter { header in
                guard let title = try attribute(kAXTitleAttribute, of: header) as? String,
                      title == "控制" || title == "Controls" else { return false }
                return try attribute(kAXRoleAttribute, of: header) as? String == kAXMenuBarItemRole
            }
            guard headers.count == 1, let header = headers.first,
                  try attribute(kAXEnabledAttribute, of: header) as? Bool == true,
                  let menu = try children(header, limit: 1).first,
                  try attribute(kAXRoleAttribute, of: menu) as? String == kAXMenuRole else {
                throw PlayerFailure.neteaseUnavailable
            }
            var labels: [Controls.Item] = []
            var elements: [AXUIElement] = []
            var repeatHeaders: [AXUIElement] = []
            for element in try children(menu, limit: 48) {
                guard let name = try attribute(kAXTitleAttribute, of: element) as? String else { continue }
                if name == "循环播放" || name == "Repeat" {
                    repeatHeaders.append(element)
                } else if Controls.Action(name) != nil, let entry = try item(element) {
                    labels.append(entry)
                    elements.append(element)
                }
            }
            // A missing repeat submenu must not disable basic transport.
            if repeatHeaders.count == 1, let header = repeatHeaders.first,
               try attribute(kAXEnabledAttribute, of: header) as? Bool == true,
               try attribute(kAXRoleAttribute, of: header) as? String == kAXMenuItemRole,
               let submenu = try? children(header, limit: 1).first,
               try attribute(kAXRoleAttribute, of: submenu) as? String == kAXMenuRole,
               let options = try? children(submenu, limit: 8) {
                for option in options {
                    if let entry = try item(option, nested: true) {
                        labels.append(entry)
                        elements.append(option)
                    }
                }
            }
            return (Controls(items: labels), elements)
        }

        func press(_ element: AXUIElement, expected: Controls.Item) throws {
            guard expected.enabled, try item(element, nested: expected.inRepeatMenu) == expected else { throw PlayerFailure.unsupported }
            try validate()
            guard AXIsProcessTrusted() else { throw PlayerFailure.accessibilityDenied }
            try prepare(element)
            // A timeout may mean the action was already accepted. Never retry a press.
            try check(AXUIElementPerformAction(element, kAXPressAction as CFString))
        }
    }
}
