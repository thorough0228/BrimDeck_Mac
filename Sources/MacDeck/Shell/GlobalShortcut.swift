import Carbon.HIToolbox

enum ShortcutAction: String, CaseIterable {
    case toggle, clipboard, files

    var title: String {
        switch self {
        case .toggle: "展开或收起面板"
        case .clipboard: "直达剪贴板"
        case .files: "直达文件中转"
        }
    }

    var defaultKey: ShortcutKey { self == .toggle ? .d : .off }
}

enum ShortcutKey: String, CaseIterable {
    case off, d, v, f, c, b, m

    var title: String { self == .off ? "关闭" : "⌃⌥" + rawValue.uppercased() }

    var code: Int? {
        switch self {
        case .off: nil
        case .d: kVK_ANSI_D
        case .v: kVK_ANSI_V
        case .f: kVK_ANSI_F
        case .c: kVK_ANSI_C
        case .b: kVK_ANSI_B
        case .m: kVK_ANSI_M
        }
    }
}

@MainActor
protocol ShortcutRegistry: AnyObject {
    func register(_ key: ShortcutKey, perform: @escaping () -> Void) -> Bool
    func remove(_ key: ShortcutKey)
}

/// Only registered keys reach this handler. Do not monitor global keyboard events.
@MainActor
final class CarbonShortcuts: ShortcutRegistry {
    private var handler: EventHandlerRef?
    private var nextID: UInt32 = 0
    private var registrations: [ShortcutKey: (id: UInt32, ref: EventHotKeyRef, perform: () -> Void)] = [:]

    private func installHandler() -> Bool {
        if handler != nil { return true }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x4D444B31 else { return OSStatus(eventNotHandledErr) }
            let registry = Unmanaged<CarbonShortcuts>.fromOpaque(userData).takeUnretainedValue()
            // Never dispatch a queued event to a later registration.
            let number = id.id
            MainActor.assumeIsolated {
                registry.registrations.values.first { $0.id == number }?.perform()
            }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
        return result == noErr
    }

    func register(_ key: ShortcutKey, perform: @escaping () -> Void) -> Bool {
        guard let code = key.code, registrations[key] == nil, installHandler() else { return false }
        nextID &+= 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey),
            EventHotKeyID(signature: 0x4D444B31, id: nextID), GetApplicationEventTarget(),
            UInt32(kEventHotKeyExclusive), &ref)
        guard status == noErr, let ref else {
            removeHandlerIfIdle()
            return false
        }
        registrations[key] = (nextID, ref, perform)
        return true
    }

    func remove(_ key: ShortcutKey) {
        if let entry = registrations.removeValue(forKey: key) { UnregisterEventHotKey(entry.ref) }
        removeHandlerIfIdle()
    }

    private func removeHandlerIfIdle() {
        if registrations.isEmpty, let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
    }
}

@MainActor
final class GlobalShortcut {
    private let registry: ShortcutRegistry
    private var bindings: [ShortcutAction: ShortcutKey] = [:]
    private var active: [ShortcutKey: ShortcutAction] = [:]
    private var perform: (ShortcutAction) -> Void = { _ in }

    init(registry: ShortcutRegistry) { self.registry = registry }

    var stored: [String: String] {
        Dictionary(uniqueKeysWithValues: bindings.map { ($0.key.rawValue, $0.value.rawValue) })
    }

    func key(for action: ShortcutAction) -> ShortcutKey { bindings[action] ?? .off }

    func status(_ action: ShortcutAction) -> String {
        let key = key(for: action)
        if key == .off || active[key] == action { return key.title }
        if let other = owner(of: key, except: action) { return "\(key.title) 与「\(other.title)」重复" }
        return "\(key.title) 已占用或不可用"
    }

    func owner(of key: ShortcutKey, except action: ShortcutAction) -> ShortcutAction? {
        guard key != .off else { return nil }
        return ShortcutAction.allCases.first { $0 != action && bindings[$0] == key }
    }

    func start(stored: [String: String], perform: @escaping (ShortcutAction) -> Void) {
        unregister()
        self.perform = perform
        for action in ShortcutAction.allCases {
            let key = stored[action.rawValue].flatMap(ShortcutKey.init(rawValue:)) ?? action.defaultKey
            bindings[action] = key
            if key != .off, active[key] == nil, reserve(key) { active[key] = action }
        }
    }

    private func reserve(_ key: ShortcutKey) -> Bool {
        registry.register(key) { [weak self] in
            guard let self, let action = self.active[key] else { return }
            self.perform(action)
        }
    }

    /// Acquire first. A failed change must leave both the live map and preferences untouched.
    func change(_ action: ShortcutAction, to key: ShortcutKey) -> String? {
        if let other = owner(of: key, except: action) { return "\(key.title) 已分配给「\(other.title)」。" }
        if key != .off && active[key] != action {
            guard reserve(key) else { return "\(key.title) 已被占用或系统无法注册，请选择其他组合。" }
        }
        let previous = self.key(for: action)
        if previous != key, active[previous] == action {
            active[previous] = nil
            registry.remove(previous)
        }
        bindings[action] = key
        if key != .off { active[key] = action }
        return nil
    }

    /// Reuse the default key if a direct action already owns it.
    func reset() -> String? {
        let key = ShortcutAction.toggle.defaultKey
        guard active[key] != nil || reserve(key) else { return "\(key.title) 已被占用或系统无法注册，无法恢复默认设置。" }
        for old in active.keys where old != key { registry.remove(old) }
        active = [key: .toggle]
        for action in ShortcutAction.allCases { bindings[action] = action.defaultKey }
        return nil
    }

    func unregister() {
        for key in active.keys { registry.remove(key) }
        active.removeAll()
        bindings.removeAll()
        perform = { _ in }
    }
}
