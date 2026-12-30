import AppKit

extension OfflineChecks {
    /// Real AppKit sheets, but only from an unstartable in-memory model. Local
    /// events target the sheet by window number and never use the pasteboard.
    static func usageSmoke() throws {
        let model = DashboardModel()
        model.showUsagePreview(.multiple)
        // Non-default switches make an accidental reset observable. The fixture
        // cannot start the receiver, read defaults or sample the system.
        model.sources.sessions = true
        model.sources.monitor = false
        try withKeyboardPreview(page: .settings, label: "Agent editor", usageFixture: model,
                                prepare: { _ in }) { window in
            let state = window.state
            guard let host = state.sheetHost, model.isUsagePreview, !model.isDemo,
                  window.isIgnoringMouse, model.usageAgents.count == 3 else {
                throw CheckFailure("Usage checks require a click-through synthetic preview")
            }
            @MainActor func wait(_ stage: String, until ready: @MainActor () -> Bool) async throws {
                let deadline = ContinuousClock.now.advanced(by: .seconds(3))
                while !ready() {
                    guard ContinuousClock.now < deadline, model.isUsagePreview, !model.isDemo,
                          window.isVisible, state.expanded else {
                        throw CheckFailure("Usage \(stage) (pinned=\(state.pinned), hostKey=\(host.isKeyWindow), " +
                            "sheet=\(state.showingSheet), sheetKey=\(host.attachedSheet?.isKeyWindow == true))")
                    }
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            @MainActor func open(_ original: CustomUsageAgent?) async throws -> NSWindow {
                AgentEditor.manual(model: model, state: state, original: original)
                try await wait("name focus") {
                    guard let sheet = host.attachedSheet, sheet.isKeyWindow, state.pinned, state.showingSheet,
                          let field = field("agent-name", in: sheet.contentView) else { return false }
                    return field.currentEditor() === sheet.firstResponder && sheet.firstResponder is NSTextView
                }
                guard let sheet = host.attachedSheet else { throw CheckFailure("Missing form sheet") }
                return sheet
            }
            @MainActor func finish(_ title: String, in sheet: NSWindow) async throws {
                guard let control = button(title, in: sheet.contentView), control.isEnabled else {
                    throw CheckFailure("Missing editor action: \(title)")
                }
                control.performClick(nil)
                try await wait("return from \(title)") {
                    !state.showingSheet && host.attachedSheet == nil && state.wantsKeyboard && window.isKey
                }
            }
            let before = model.sources
            state.addingAgent = true
            let sheet = try await open(nil)
            for (letter, key) in zip(["n", "o", "v", "a"], [45, 31, 9, 0]) {
                try press(letter, UInt16(key), in: sheet)
            }
            try await wait("name input") { (sheet.firstResponder as? NSTextView)?.string == "nova" }
            try press("\t", 48, in: sheet)
            try await wait("tab to percentage") {
                guard let percent = field("agent-percent", in: sheet.contentView) else { return false }
                return percent.currentEditor() === sheet.firstResponder && sheet.firstResponder is NSTextView
            }
            try press("7", 26, in: sheet)
            try press("8", 28, in: sheet)
            try await wait("percentage input") { (sheet.firstResponder as? NSTextView)?.string == "78" }
            try await finish("添加", in: sheet)
            let saved = model.sources.customAgents
            guard saved.count == before.customAgents.count + 1, let entry = saved.last,
                  entry.name == "nova", entry.remainingPercent == 78, entry.fileURL == nil,
                  state.usagePage == 1, state.usageSettingsPage == 1, !state.addingAgent else {
                throw CheckFailure("Manual agent submit or page selection")
            }
            try press("1", 18, in: host, modifiers: .command)
            try await wait("usage after save") { state.page == .usage && state.usagePage == 1 && window.isKey }
            try press("4", 21, in: host, modifiers: .command)
            try await wait("manager after save") {
                state.page == .settings && state.settingsSection == .sources && state.usageSettingsPage == 1 && window.isKey
            }
            let edit = try await open(entry)
            try press("a", 0, in: edit)
            try await wait("edit name") {
                guard let text = (edit.firstResponder as? NSTextView)?.string else { return false }
                return !text.isEmpty && text != entry.name
            }
            try await finish("取消", in: edit)
            guard model.sources.customAgents == saved else { throw CheckFailure("Cancelled edit persisted") }
            AgentEditor.remove(.custom(entry), model: model, state: state)
            try await wait("removal confirmation") {
                guard let sheet = host.attachedSheet, sheet.isKeyWindow else { return false }
                return button("移除", in: sheet.contentView)?.isEnabled == true
            }
            guard let confirmation = host.attachedSheet else { throw CheckFailure("Missing confirmation sheet") }
            try await finish("移除", in: confirmation)
            try await wait("manager page after removal") {
                state.usageSettingsPage == 0 && state.page == .settings && state.settingsSection == .sources
            }
            guard model.sources == before, model.usageAgents.count == 3, state.usagePage == 1 else {
                throw CheckFailure("Removing an agent changed another source, switch or valid dashboard page")
            }
            try press("\u{1b}", 53, in: host)
        }
        print("PASS: isolated agent sheets, Tab, 78% submit, Command-1/4 pagination, cancel, remove, page fallback, source preservation, focus and Esc")
    }

    static func field(_ identifier: String, in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if view.identifier?.rawValue == identifier { return view as? NSTextField }
        for child in view.subviews {
            if let hit = field(identifier, in: child) { return hit }
        }
        return nil
    }

    static func button(_ title: String, in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.title == title { return button }
        for child in view.subviews {
            if let hit = button(title, in: child) { return hit }
        }
        return nil
    }

    static func press(_ text: String, _ code: UInt16, in window: NSWindow,
                              modifiers: NSEvent.ModifierFlags = []) throws {
        guard window.isKeyWindow else { throw CheckFailure("Editor lost key window") }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
            else { throw CheckFailure("Local editor keyboard event") }
            NSApp.postEvent(event, atStart: false)
        }
    }
}
