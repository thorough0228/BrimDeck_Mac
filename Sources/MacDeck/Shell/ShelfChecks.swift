import AppKit

extension OfflineChecks {
    private static func waitForShelf(_ stage: String, _ window: IslandWindow,
                                     until ready: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !ready() {
            guard ContinuousClock.now < deadline else {
                let state = window.state
                throw CheckFailure("Shelf \(stage) (page=\(state.page), section=\(state.transferSection), " +
                    "expanded=\(state.expanded), pin=\(state.pinned), key=\(window.isKey), " +
                    "cancel=\(state.onCancelTransfer != nil), settled=\(window.settled))")
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Check each prefix in the actual field editor and in the per-window search model.
    static func checkShelfInput(window: IslandWindow, host: NSWindow, session: TransferSession,
                                editor: NSTextView, files: Bool = false) async throws {
        let keys = files ? [("p", 35), ("d", 2), ("f", 3)] : [("m", 46), ("i", 34), ("n", 45), ("t", 17)]
        var prefix = ""
        for (letter, code) in keys {
            prefix += letter
            try press(letter, UInt16(code), in: host)
            try await waitForShelf("input length \(prefix.count)", window) {
                window.state.wantsKeyboard && window.isKey && host.firstResponder === editor && editor.isEditable &&
                    editor.string == prefix && session.query == prefix && session.editing
            }
        }
        guard files ? !session.files.isEmpty : !session.clips.isEmpty else { throw CheckFailure("Empty shelf result") }
        try press("\u{1b}", 53, in: host)
        try await waitForShelf("leave editor", window) {
            window.isKey && window.state.wantsKeyboard && window.state.page == .transfer &&
                !session.editing && session.query == prefix && window.state.onCancelTransfer != nil &&
                (host.firstResponder as? NSTextView)?.isEditable != true
        }
    }

    static func clearShelfQuery(window: IslandWindow, host: NSWindow, session: TransferSession) async throws {
        try press("\u{1b}", 53, in: host)
        try await waitForShelf("clear query only", window) {
            window.state.onCancelTransfer == nil && session.query.isEmpty && !session.editing &&
                window.state.wantsKeyboard && window.isKey && window.state.page == .transfer
        }
    }

    /// Two independent click-through panels share synthetic data. Only the frame
    /// selection uses a simulated second screen. All input goes to AppKit locally.
    static func shelfSmoke() throws {
        var demo: DashboardModel?
        try withKeyboardPreview(page: .transfer, label: "Shelf", clickThrough: true, prepare: { model in
            guard model.isDemo, model.transfer.isDemo, !model.transfer.monitoring else {
                throw CheckFailure("Unisolated shelf demo")
            }
            demo = model
        }) { window in
            guard let model = demo, let host = window.state.sheetHost, let screen = host.screen else {
                throw CheckFailure("Missing demo host")
            }
            let layout = DeckLayout(screen: screen, style: .automatic)
            let other = IslandWindow(model: model, layout: layout, interactive: false)
            defer { other.stop() }
            other.configure(layout, hover: false, passThrough: true, hidden: false)
            let panels = [window, other]
            let frames = [screen.frame, screen.frame.offsetBy(dx: -screen.frame.width, dy: 0)]
            @MainActor func route(_ action: ShortcutAction, _ index: Int, hidden: Bool = false) {
                let point = CGPoint(x: frames[index].midX, y: frames[index].midY)
                PanelRequest(action).present(in: panels, frames: frames, pointer: point, temporary: hidden ? layout : nil)
            }
            @MainActor func opened(_ target: IslandWindow, _ section: TransferSection) async throws {
                try await waitForShelf("direct \(section)", target) {
                    target.isVisible && target.isKey && target.isIgnoringMouse && target.settled &&
                        target.state.wantsKeyboard && target.state.page == .transfer &&
                        target.state.transferSection == section
                }
                target.flushDisplay()
                try await Task.sleep(for: .milliseconds(100))
            }
            @MainActor func find(_ target: IslandWindow, _ session: TransferSession,
                                 existing: String = "") async throws -> NSTextView {
                guard let panel = target.state.sheetHost else { throw CheckFailure("Missing search window") }
                try press("f", 3, in: panel, modifiers: .command)
                try await waitForShelf("Command-F", target) {
                    guard let editor = panel.firstResponder as? NSTextView else { return false }
                    return target.isKey && editor.window === panel && editor.isEditable && session.editing &&
                        session.query == existing && editor.string == existing && target.state.onCancelTransfer != nil
                }
                guard let editor = panel.firstResponder as? NSTextView else { throw CheckFailure("Missing search editor") }
                return editor
            }
            let first = model.transferSession(for: window.state)
            let second = model.transferSession(for: other.state)
            guard let secondHost = other.state.sheetHost, first !== second else { throw CheckFailure("Shared shelf session") }
            route(.clipboard, 0)
            try await opened(window, .clipboard)
            let editor = try await find(window, first)
            try await checkShelfInput(window: window, host: host, session: first, editor: editor)
            window.flushDisplay()
            let scale = min(host.frame.width / DeckLayout.dashboard.width, host.frame.height / DeckLayout.dashboard.height)
            let location = CGPoint(x: host.frame.width / 2 + 164 * scale, y: host.frame.height / 2 + 31 * scale)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
                else { throw CheckFailure("Shelf detail click") }
                NSApp.postEvent(event, atStart: false)
            }
            try await waitForShelf("open detail", window) { first.showingDetail && first.query == "mint" }
            try press("\u{1b}", 53, in: host)
            try await waitForShelf("return from detail", window) {
                !first.showingDetail && first.query == "mint" && window.state.wantsKeyboard && window.isKey
            }
            let clipIDs = model.transfer.clips.map(\.id)
            first.requestRemoval()
            guard case .clearClips = first.layer else { throw CheckFailure("Missing removal prompt") }
            try press("\u{1b}", 53, in: host)
            try await waitForShelf("dismiss confirmation", window) {
                first.isList && first.query == "mint" && model.transfer.clips.map(\.id) == clipIDs && window.isKey
            }
            route(.files, 1)
            try await opened(other, .files)
            let filesEditor = try await find(other, second)
            try await checkShelfInput(window: other, host: secondHost, session: second, editor: filesEditor, files: true)
            guard window.state.transferSection == .clipboard, first.query == "mint", !window.isKey else {
                throw CheckFailure("Search crossed displays")
            }
            route(.files, 0)
            try await opened(window, .files)
            _ = try await find(window, first, existing: "mint")
            try press("\u{1b}", 53, in: host)
            try await waitForShelf("file editor preserved query", window) { !first.editing && first.query == "mint" }
            route(.clipboard, 0)
            try await opened(window, .clipboard)
            guard first.query == "mint", second.query == "pdf", other.state.transferSection == .files else {
                throw CheckFailure("Subpage switch changed search")
            }
            try await clearShelfQuery(window: window, host: host, session: first)
            let sheet = NSAlert()
            sheet.messageText = "MacDeck 中转测试"
            sheet.addButton(withTitle: "取消")
            window.state.present(sheet) { _ in }
            try await waitForShelf("test sheet", window) { window.state.showingSheet && host.attachedSheet != nil }
            route(.files, 0)
            route(.clipboard, 1)
            route(.toggle, 0)
            guard window.state.showingSheet, window.state.transferSection == .clipboard,
                  other.state.transferSection == .files, second.query == "pdf" else {
                throw CheckFailure("Shortcut interrupted a sheet")
            }
            window.state.cancelSheet()
            try await waitForShelf("sheet release", window) { !window.state.showingSheet && window.isKey }
            try press("\u{1b}", 53, in: host)
            try await waitForShelf("collapse", window) { !window.state.expanded && !window.isKey && window.settled }
            route(.toggle, 1)
            guard second.query.isEmpty, !other.state.expanded, other.state.onCancelTransfer == nil else {
                throw CheckFailure("Collapsed shelf retained query")
            }

            for panel in panels { panel.stop() }
            route(.files, 1, hidden: true)
            try await opened(other, .files)
            guard !window.isVisible, other.temporary else { throw CheckFailure("Hidden direct route") }
            route(.clipboard, 0, hidden: true)
            try await opened(window, .clipboard)
            guard !other.isVisible, !other.temporary, window.temporary else { throw CheckFailure("Hidden handoff") }
            try press("\u{1b}", 53, in: host)
            try await waitForShelf("restore hidden", window) {
                !window.isVisible && !window.temporary && !window.isKey && !window.acceptsKeyboard
            }
            guard model.isDemo, model.transfer.isDemo, !model.transfer.monitoring else { throw CheckFailure("Shelf isolation") }
            window.configure(layout, hover: false, passThrough: true, hidden: false)
        }
        print("PASS: direct shelf routes, Command-F on both subpages, detail and layered Esc, independent searches, sheet guard, hidden handoff")
    }
}
