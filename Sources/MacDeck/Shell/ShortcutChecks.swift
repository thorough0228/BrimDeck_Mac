import AppKit

/// Simulate the OS registration table. No Carbon handler or preference domain is created.
@MainActor
private final class TestRegistry: ShortcutRegistry {
    var reserved = Set<ShortcutKey>()
    var callbacks: [ShortcutKey: () -> Void] = [:]
    var attempts = 0

    func register(_ key: ShortcutKey, perform: @escaping () -> Void) -> Bool {
        attempts += 1
        guard key != .off, callbacks[key] == nil, !reserved.contains(key) else { return false }
        callbacks[key] = perform
        return true
    }

    func remove(_ key: ShortcutKey) { callbacks[key] = nil }
}

extension OfflineChecks {
    static func shortcutChecks() -> [String] {
        let registry = TestRegistry()
        let shortcuts = GlobalShortcut(registry: registry)
        var actions: [ShortcutAction] = []
        func send(_ key: ShortcutKey) -> ShortcutAction? {
            actions.removeAll()
            registry.callbacks[key]?()
            return actions.count == 1 ? actions.first : nil
        }
        shortcuts.start(stored: [:]) { actions.append($0) }
        let initial = shortcuts.stored
        guard registry.callbacks.count == 1, send(.d) == .toggle, shortcuts.key(for: .clipboard) == .off,
              shortcuts.key(for: .files) == .off else { return ["Shortcut defaults"] }
        guard shortcuts.change(.clipboard, to: .v) == nil, shortcuts.change(.files, to: .f) == nil,
              send(.v) == .clipboard, send(.f) == .files else { return ["Direct shortcuts"] }
        let before = shortcuts.stored
        let attempts = registry.attempts
        guard shortcuts.change(.clipboard, to: .f) != nil, registry.attempts == attempts,
              shortcuts.stored == before, send(.v) == .clipboard, send(.f) == .files else {
            return ["Duplicate shortcut replaced an existing binding"]
        }
        registry.reserved.insert(.c)
        guard shortcuts.change(.toggle, to: .c) != nil, shortcuts.stored == before, send(.d) == .toggle,
              registry.callbacks[.c] == nil else { return ["Unavailable key rollback"] }
        guard shortcuts.change(.toggle, to: .b) == nil, registry.callbacks[.d] == nil,
              send(.b) == .toggle, shortcuts.change(.files, to: .off) == nil, registry.callbacks[.f] == nil
        else { return ["Change or disable shortcut"] }
        let saved = shortcuts.stored
        registry.reserved = [.v, .d]
        shortcuts.start(stored: saved) { actions.append($0) }
        guard shortcuts.stored == saved, registry.callbacks.count == 1, send(.b) == .toggle,
              shortcuts.status(.clipboard).contains("不可用"), shortcuts.reset() != nil,
              shortcuts.stored == saved, send(.b) == .toggle else { return ["Restart or failed reset rollback"] }
        registry.reserved = []
        guard shortcuts.change(.clipboard, to: .v) == nil, send(.v) == .clipboard,
              shortcuts.change(.files, to: .d) == nil, send(.d) == .files, shortcuts.reset() == nil,
              shortcuts.stored == initial, registry.callbacks.count == 1, send(.d) == .toggle else {
            return ["Retry or reuse default key on reset"]
        }
        shortcuts.start(stored: ["toggle": "d", "files": "d", "clipboard": "invalid"]) { actions.append($0) }
        guard registry.callbacks.count == 1, send(.d) == .toggle, shortcuts.status(.files).contains("重复"),
              shortcuts.change(.files, to: .off) == nil, send(.d) == .toggle,
              shortcuts.change(.toggle, to: .off) == nil, registry.callbacks.isEmpty,
              shortcuts.reset() == nil, send(.d) == .toggle else { return ["Invalid preferences or disable all"] }
        shortcuts.unregister()
        return registry.callbacks.isEmpty ? [] : ["Shortcut cleanup"]
    }
}
