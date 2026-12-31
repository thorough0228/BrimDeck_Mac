import AppKit
import SwiftUI

struct CompactSurface: View {
    @ObservedObject var model: DashboardModel
    let layout: DeckLayout

    var body: some View {
        if layout.isLine {
            Capsule()
                .fill(Color.black.opacity(0.94))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5))
                .frame(width: layout.compactRect.width, height: layout.compactRect.height)
        } else {
            CompactView(model: model, gap: layout.gap)
                .frame(width: layout.compactRect.width, height: DeckLayout.compact.height)
                .scaleEffect(x: 1, y: min(1, layout.compactRect.height / DeckLayout.compact.height))
                .frame(width: layout.compactRect.width, height: layout.compactRect.height)
                .background(Color.black)
                .clipShape(UnevenRoundedRectangle(
                    topLeadingRadius: layout.gap > 0 ? 0 : 16,
                    bottomLeadingRadius: 16, bottomTrailingRadius: 16,
                    topTrailingRadius: layout.gap > 0 ? 0 : 16
                ))
                .environment(\.colorScheme, .dark)
        }
    }
}

struct DetailSurface: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var state: DeckState
    let size: CGSize

    var body: some View {
        DashboardView(model: model, state: state)
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
                .receive(on: DispatchQueue.main)) { _ in state.refreshPlannerDate() }
            .onChange(of: model.usageAgents.count, initial: true) { _, _ in
                state.reconcileUsagePages(model.usageAgents)
            }
            .onChange(of: model.isDemo) { _, _ in
                state.cancelSheet()
                if state.addingAgent { state.addingAgent = false }
            }
            .frame(width: DeckLayout.dashboard.width, height: DeckLayout.dashboard.height)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .scaleEffect(min(size.width / DeckLayout.dashboard.width, size.height / DeckLayout.dashboard.height))
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
    }
}

/// Only a pin or a shortcut may take keyboard focus. A preview button still gets the first click.
@MainActor
private final class DashboardHost: NSHostingView<DetailSurface> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
private final class IslandPanel: NSPanel {
    var acceptsKeyboard = false
    var compactClick: (() -> Void)?
    var closeAction: (() -> Void)?
    var menuAction: (() -> Void)?
    var hoverAction: ((Bool) -> Void)?
    var navigationAction: ((NSEvent) -> Bool)?

    var demoClick: ((NSPoint) -> Void)?

    override var canBecomeKey: Bool { acceptsKeyboard }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func sendEvent(_ event: NSEvent) {
        if (event.type == .keyDown || event.type == .scrollWheel), navigationAction?(event) == true { return }
        if event.type == .keyDown && event.keyCode == 53 && (firstResponder as? NSTextView)?.hasMarkedText() != true {
            closeAction?()
            return
        }
        if event.type == .rightMouseDown { menuAction?(); return }
        if event.type == .leftMouseDown { demoClick?(event.locationInWindow) }
        if event.type == .leftMouseDown, let compactClick { compactClick(); return }
        super.sendEvent(event)
    }

    override func mouseEntered(with event: NSEvent) { hoverAction?(true) }
    override func mouseExited(with event: NSEvent) { hoverAction?(false) }
}

/// One unpinned preview. Only a confirmed pointer exit can reverse the ensuing close.
struct PreviewHover {
    let layout: DeckLayout
    private var outside = 0

    init(layout: DeckLayout) { self.layout = layout }

    mutating func shouldClose(at point: CGPoint, blocked: Bool) -> Bool {
        outside = blocked || layout.insideHoverPath(point) ? 0 : outside + 1
        return outside >= 4
    }

    func shouldResume(at point: CGPoint, in current: DeckLayout, hover: Bool, passThrough: Bool,
                      hidden: Bool, blocked: Bool) -> Bool {
        outside >= 4 && layout == current && hover && !passThrough && !hidden && !blocked
            && layout.insideCompact(point)
    }
}

@MainActor
final class IslandWindow {
    let state = DeckState()
    private let model: DashboardModel
    private let panel: IslandPanel
    private let surface = FileDropSurface()
    private let compact: NSHostingView<CompactSurface>
    private var detail: DashboardHost?
    private var layout: DeckLayout
    private var hoverTask: Task<Void, Never>?
    private var leaveTask: Task<Void, Never>?
    private var animationTask: Task<Void, Never>?
    private var progress: CGFloat = 0
    private var hover = true
    private var speed = HoverSpeed.normal
    private var passThrough = false
    private var hidden = true
    private(set) var temporary = false
    private var followCompact = true
    private var navigationScroll = NavigationScroll()
    private var suppressHover = false
    private let interactive: Bool
    private let reduceMotion: () -> Bool
    private let pointer: () -> (location: CGPoint, pressed: Bool)
    var visibilityChanged: () -> Void = {}
    var isKey: Bool { panel.isKeyWindow }
    var frame: CGRect { panel.frame }
    var isVisible: Bool { panel.isVisible }
    var showingDetail: Bool { detail?.window === panel && detail?.alphaValue == 1 }
    var settled: Bool { animationTask == nil && (state.expanded ? showingDetail : detail == nil) }

    func flushDisplay() {
        surface.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        CATransaction.flush()
    }
    var isIgnoringMouse: Bool { panel.ignoresMouseEvents }
    var acceptsKeyboard: Bool { panel.canBecomeKey }

    init(model: DashboardModel, layout: DeckLayout, interactive: Bool = true,
         reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
         pointer: @escaping () -> (location: CGPoint, pressed: Bool) = {
             (NSEvent.mouseLocation, NSEvent.pressedMouseButtons != 0)
         }) {
        self.pointer = pointer
        self.reduceMotion = reduceMotion
        self.interactive = interactive
        self.model = model
        self.layout = layout
        compact = NSHostingView(rootView: CompactSurface(model: model, layout: layout))
        panel = IslandPanel(contentRect: layout.compactRect, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.animationBehavior = .none
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenPrimary]
        panel.hoverAction = { [weak self] inside in self?.track(inside) }
        panel.closeAction = { [weak self] in
            guard let self, !self.state.showingSheet else { return }
            if self.state.page == .notifications, let cancel = self.state.onCancelSearch { cancel() }
            else { self.collapse() }
        }
        panel.navigationAction = { [weak self] event in self?.navigate(event) ?? false }
        panel.menuAction = { [weak self] in self?.state.onPreferences() }
        state.onClose = { [weak self] in self?.collapse() }
        state.onPinChange = { [weak self] in self?.updateFocus() }
        if interactive || model.isUsagePreview || model.isDemo { state.sheetHost = panel }

        surface.wantsLayer = true
        surface.layer?.masksToBounds = true
        surface.layer?.backgroundColor = NSColor.black.cgColor
        surface.addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: panel))
        compact.sizingOptions = []
        surface.addSubview(compact)
        panel.contentView = surface
        if interactive {
            surface.registerForDraggedTypes([.fileURL])
            surface.target = { [weak self] in self?.dropTarget }
            surface.onHover = { [weak self] in self?.hoverTask?.cancel() }
            surface.receive = { [weak self] board, point, operations in
                guard let self else { return false }
                return self.dropTarget.receive(board.pasteboardItems ?? [], at: point, operations: operations,
                                               transfer: self.model.transfer, state: self.state) {
                    self.expand(pinned: false, page: .transfer)
                }
            }
        }
    }

    private var dropTarget: FileDropTarget {
        FileDropTarget(layout: layout, expanded: state.expanded,
                       enabled: interactive && !hidden && panel.isVisible && !panel.ignoresMouseEvents
                           && animationTask == nil && panel.attachedSheet == nil && !model.isDemo && !model.transfer.isDemo)
    }

    func configure(_ newLayout: DeckLayout, hover: Bool, passThrough: Bool, hidden: Bool,
                   speed: HoverSpeed = .normal, followCompact: Bool = true) {
        hoverTask?.cancel()
        surface.clearFeedback()
        self.hover = hover
        self.speed = speed
        self.passThrough = passThrough
        self.followCompact = followCompact
        temporary = false
        if hidden { stop(); return }
        let changed = newLayout != layout
        let reposition = self.hidden || changed
        self.hidden = false
        if reposition {
            layout = newLayout
            if changed { compact.rootView = CompactSurface(model: model, layout: layout) }
            collapse(immediate: true)
            panel.orderFrontRegardless()
        } else if !state.expanded {
            if animationTask != nil && (!hover || passThrough) {
                collapse(immediate: true)
            } else if animationTask == nil {
                panel.ignoresMouseEvents = passThrough || !interactive
            }
        }
    }

    func stop() {
        hidden = true
        panel.orderOut(nil)
        collapse(immediate: true)
    }

    /// The application's hidden preference remains true. Only the requested
    /// display is shown, even when normal operation uses one panel per display.
    static func presentTemporarily(_ target: IslandWindow, among windows: [IslandWindow],
                                   on layout: DeckLayout, page: DeckPage?) {
        guard windows.contains(where: { $0 === target }),
              !windows.contains(where: { $0.state.showingSheet }) else { return }
        for other in windows where other !== target && other.temporary { other.stop() }
        if !target.temporary || target.layout != layout {
            target.configure(layout, hover: false, passThrough: false, hidden: false)
            target.temporary = true
        }
        target.expand(pinned: true, page: page)
    }

    func expand(pinned: Bool, page: DeckPage? = nil, compactPoint: CGPoint? = nil) {
        guard !hidden, !state.showingSheet else { return }
        hoverTask?.cancel()
        let opening = !state.expanded
        if opening { state.refreshPlannerDate() }
        if opening, detail == nil, page == nil, followCompact, !surface.highlighted,
           let point = compactPoint, let right = layout.compactRightSide(at: point),
           let route = model.compactRoute(right: right) {
            state.openCompact(route, model: model)
        } else {
            let latestWait = model.isDemo || page != nil || state.expanded || detail != nil ? nil : model.sessions.lazy
                .filter { $0.state == .waiting }.map(\.updatedAt).max()
            state.selectPage(requested: page, latestWait: latestWait, reopening: detail != nil)
        }
        if opening {
            state.expanded = true
            visibilityChanged()
            panel.ignoresMouseEvents = !interactive
            if detail == nil {
                let host = DashboardHost(rootView: DetailSurface(model: model, state: state, size: layout.detailRect.size))
                host.sizingOptions = []
                host.alphaValue = 0
                host.frame = CGRect(origin: .zero, size: layout.detailRect.size)
                surface.addSubview(host)
                detail = host
            }
            transition(immediate: false)
        }
        if pinned && !state.pinned { state.pinned = true }
        else if opening || pinned { updateFocus() }
    }

    func collapse(immediate: Bool = false, hoverExit: PreviewHover? = nil) {
        // A normal toggle must not silently dismiss unsaved edits. Forced layout
        // changes and teardown end the sheet with cancellation, never acceptance.
        if state.showingSheet {
            guard immediate else { return }
            state.cancelSheet()
        }
        hoverTask?.cancel()
        leaveTask?.cancel()
        navigationScroll = NavigationScroll()
        let restoreHidden = temporary
        if restoreHidden {
            temporary = false
            hidden = true
            panel.orderOut(nil)
        }
        let wasExpanded = state.expanded
        if wasExpanded { state.expanded = false }
        if state.pinned { state.pinned = false }
        if wasExpanded { visibilityChanged() }
        panel.ignoresMouseEvents = true
        transition(immediate: immediate || restoreHidden, hoverExit: hoverExit)
    }

    private func updateFocus() {
        leaveTask?.cancel()
        if state.wantsKeyboard {
            panel.acceptsKeyboard = true
            panel.makeKeyAndOrderFront(nil)
        } else {
            if panel.isKeyWindow {
                panel.makeFirstResponder(nil)
                panel.resignKey()
            }
            panel.acceptsKeyboard = false
            if state.expanded { monitorLeave() }
        }
    }

    private func navigate(_ event: NSEvent) -> Bool {
        let ready = state.expanded && settled && !state.showingSheet && panel.attachedSheet == nil
        let editing = (panel.firstResponder as? NSTextView)?.isEditable == true ||
            (state.page == .notifications && state.onCancelSearch != nil)
        let modifiers = event.modifierFlags.intersection([.control, .option, .command, .shift])
        if event.type == .keyDown {
            // LSUIElement has no Edit menu to dispatch Select All to a field
            // editor. Limit it to our own key window and leave IME input alone.
            if ready, panel.isKeyWindow, modifiers == .command, event.charactersIgnoringModifiers == "a",
               let text = panel.firstResponder as? NSTextView, text.isEditable, !text.hasMarkedText() {
                text.selectAll(nil)
                return true
            }
            guard ready, !editing, panel.isKeyWindow, state.pinned, event.keyCode == 48,
                  modifiers == .control || modifiers == [.control, .shift] else { return false }
            if !event.isARepeat { state.stepPage(by: modifiers.contains(.shift) ? -1 : 1) }
            return true
        }
        guard event.type == .scrollWheel else { return false }
        let point = event.window == nil ? panel.convertPoint(fromScreen: event.locationInWindow) : event.locationInWindow
        let allowed = ready && !editing && modifiers.isEmpty && state.navigationViews.allObjects.contains { view in
            view.window === panel && !view.isHiddenOrHasHiddenAncestor && view.convert(view.bounds.intersection(view.visibleRect), to: nil).contains(point)
        }
        if let direction = navigationScroll.step(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                precise: event.hasPreciseScrollingDeltas, phase: event.phase, momentum: event.momentumPhase,
                time: event.timestamp, allowed: allowed) {
            state.stepPage(by: direction)
        }
        return allowed
    }

    private func transition(immediate: Bool, hoverExit: PreviewHover? = nil) {
        surface.clearFeedback()
        animationTask?.cancel()
        animationTask = nil
        let motion = DeckTransition(from: progress, expanding: state.expanded,
            reduceMotion: immediate || reduceMotion())
        guard motion.duration > 0 else { render(motion.end); return }
        let start = ProcessInfo.processInfo.systemUptime
        // A single live container clips two fixed-size hosts. Only their origins and opacity
        // change during the reveal, so SwiftUI does not reflow the dashboard on each tick.
        animationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                // During close the panel is click-through and may never receive mouseEntered.
                // Check before the final render too, while the original detail host still exists.
                if let hoverExit {
                    let input = self.pointer()
                    if hoverExit.shouldResume(at: input.location, in: self.layout, hover: self.hover,
                        passThrough: self.passThrough, hidden: self.hidden,
                        blocked: input.pressed || self.panel.attachedSheet != nil) {
                        self.expand(pinned: false)
                        return
                    }
                }
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                let value = motion.progress(after: elapsed)
                self.render(value)
                if value == motion.end {
                    self.animationTask = nil
                    return
                }
                let remaining = motion.duration - (ProcessInfo.processInfo.systemUptime - start)
                if remaining > 0 {
                    do { try await Task.sleep(for: .seconds(min(0.015, remaining))) } catch { return }
                }
            }
        }
    }

    private func render(_ value: CGFloat) {
        progress = value
        let rect = layout.frame(at: value)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if panel.frame != rect { panel.setFrame(rect, display: false) }
        let radius = min(16, layout.compactRect.height / 2)
        surface.layer?.cornerRadius = radius + (24 - radius) * value
        let corners: CACornerMask = layout.gap > 0 && value == 0
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        if surface.layer?.maskedCorners != corners { surface.layer?.maskedCorners = corners }
        let compactAlpha = max(0, 1 - value * 2.5)
        let hideCompact = compactAlpha == 0 || hidden
        if !hideCompact {
            let size = layout.compactRect.size
            let frame = CGRect(x: round((rect.width - size.width) / 2), y: rect.height - size.height,
                               width: size.width, height: size.height)
            if compact.frame != frame { compact.frame = frame }
            if compact.alphaValue != compactAlpha { compact.alphaValue = compactAlpha }
        }
        if compact.isHidden != hideCompact { compact.isHidden = hideCompact }
        if let detail {
            let origin = CGPoint(x: round((rect.width - layout.detailRect.width) / 2),
                                 y: rect.height - layout.detailRect.height)
            if detail.frame.origin != origin { detail.setFrameOrigin(origin) }
            let alpha = max(0, (value - 0.2) / 0.8)
            if detail.alphaValue != alpha { detail.alphaValue = alpha }
        }
        if value == 0 && !state.expanded {
            // A manual close or relocation under a stationary pointer needs a fresh entry.
            suppressHover = layout.insideCompact(pointer().location)
            detail?.removeFromSuperview()
            detail = nil
            panel.ignoresMouseEvents = passThrough || hidden || !interactive
            panel.compactClick = { [weak self] in
                guard let self else { return }
                let point = self.pointer().location
                guard self.layout.insideCompact(point) else { return }
                self.expand(pinned: true, compactPoint: point)
            }
        } else if value == 1 && state.expanded {
            panel.compactClick = nil
        }
        if value == 0 || value == 1 {
            panel.hasShadow = value == 1 || (layout.gap == 0 && !layout.isLine)
            panel.invalidateShadow()
        }
    }

    private func track(_ inside: Bool) {
        hoverTask?.cancel()
        if !inside { suppressHover = false; return }
        guard hover, !suppressHover, !surface.highlighted, !passThrough, !hidden, !state.expanded, animationTask == nil,
              !pointer().pressed else { return }
        let delay = speed.rawValue
        hoverTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let self, !self.state.expanded else { return }
            let input = self.pointer()
            guard !input.pressed, self.layout.insideCompact(input.location) else { return }
            self.expand(pinned: false, compactPoint: input.location)
        }
    }

    // Only an unpinned preview checks the short gap from the cutout to the sheet.
    private func monitorLeave() {
        var preview = PreviewHover(layout: layout)
        leaveTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard let self, self.state.expanded, !self.state.pinned else { return }
                let input = self.pointer()
                if preview.shouldClose(at: input.location,
                    blocked: input.pressed || self.surface.highlighted || self.panel.attachedSheet != nil) {
                    self.collapse(hoverExit: preview)
                    return
                }
            }
        }
    }
}

extension IslandWindow {
    /// Only for --transfer-smoke-test. Dispatch directly to this demo window, never
    /// through a system event source, the real pointer, a paste operation or accessibility.
    func checkDemoSearch(waitForClick: Bool) async throws {
        guard model.isDemo, model.transfer.isDemo, state.page == .transfer, !state.pinned,
              !dropTarget.enabled else { throw CheckFailure("Transfer smoke isolation") }
        let scale = min(frame.width / DeckLayout.dashboard.width, frame.height / DeckLayout.dashboard.height)
        // Search toolbar center is 117 pt below the top in the 600 × 388 layout.
        let location = CGPoint(x: frame.width / 2 - 180 * scale, y: frame.height / 2 + 77 * scale)
        if waitForClick {
            var clicked = false
            // Observe only clicks dispatched to this demo panel, never other applications.
            panel.demoClick = { point in
                if abs(point.y - location.y) <= 15 * scale,
                   point.x >= self.frame.width / 2 - 284 * scale, point.x <= self.frame.width / 2 + 44 * scale {
                    clicked = true
                }
            }
            defer { panel.demoClick = nil }
            print("READY: click the search field in the MacDeck transfer demo within 45 seconds.")
            fflush(stdout)
            let deadline = ContinuousClock.now.advanced(by: .seconds(45))
            while !clicked, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(40))
                guard model.isDemo, model.transfer.isDemo, state.expanded, state.page == .transfer else {
                    throw CheckFailure("Left the isolated transfer demo")
                }
            }
            guard clicked else { throw CheckFailure("Timed out waiting for demo search click") }
        } else {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
                else { throw CheckFailure("Local search click") }
                NSApp.postEvent(event, atStart: false)
            }
        }
        let timeout = ContinuousClock.now.advanced(by: .seconds(1))
        while ContinuousClock.now < timeout {
            if state.pinned, panel.isKeyWindow, panel.firstResponder is NSTextView { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard model.isDemo, model.transfer.isDemo, state.page == .transfer, state.pinned, panel.isKeyWindow, panel.canBecomeKey,
              let editor = panel.firstResponder as? NSTextView, editor.window === panel, editor.isEditable else {
            throw CheckFailure("Search focus (pinned=\(state.pinned), key=\(panel.isKeyWindow), responder=\(String(describing: panel.firstResponder.map { type(of: $0) })))")
        }
        for (text, code) in zip(["m", "i", "n", "t"], [46, 34, 45, 17]) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code))
                else { throw CheckFailure("Local search key") }
                NSApp.postEvent(event, atStart: false)
            }
        }
        try await Task.sleep(for: .milliseconds(150))
        guard panel.isKeyWindow, panel.firstResponder === editor, editor.string == "mint" else {
            throw CheckFailure("Search field did not receive local key events")
        }
        guard let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
        else { throw CheckFailure("Local Esc event") }
        NSApp.postEvent(escape, atStart: false)
    }
}

extension IslandWindow {
    /// Only the demo panel receives the events. Do not invoke page actions or edit field values directly.
    func checkNavigation(waitForClick: Bool) async throws {
        func requireDemo() throws {
            guard model.isDemo, model.weather.isDemo, model.inbox.isDemo, model.agenda.isDemo,
                  state.expanded, panel.isVisible else { throw CheckFailure("Left isolated navigation demo") }
        }
        func postKey(_ text: String, _ code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
            try requireDemo()
            guard panel.isKeyWindow, panel.canBecomeKey else { throw CheckFailure("Navigation window lost focus") }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
                else { throw CheckFailure("Local keyboard event") }
                NSApp.postEvent(event, atStart: false)
            }
        }
        func awaitInput(_ prompt: String, ready: () -> Bool) async throws {
            if waitForClick {
                print("READY: \(prompt) within 45 seconds.")
                fflush(stdout)
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(waitForClick ? 45 : 2))
            while !ready() {
                try requireDemo()
                guard ContinuousClock.now < deadline else { throw CheckFailure(prompt + " (key=\(panel.isKeyWindow))") }
                try await Task.sleep(for: .milliseconds(30))
            }
        }
        try requireDemo()
        if !waitForClick { expand(pinned: true) }
        try await awaitInput("Click the pin in the top right of the sessions demo") { state.pinned && panel.isKeyWindow }
        let codes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29] // ANSI 1…9, 0
        for (index, expected) in DeckPage.allCases.enumerated() {
            guard state.page != expected else { throw CheckFailure("Navigation test needs a page change") }
            try postKey(expected.shortcutDigit, codes[index], modifiers: .command)
            try await Task.sleep(for: .milliseconds(200))
            guard state.page == expected, state.pinned, panel.isKeyWindow, showingDetail else {
                throw CheckFailure("Command-\(expected.shortcutDigit) did not open \(expected.rawValue)")
            }
        }
        try requireDemo()
        model.weather.clear()
        try postKey(DeckPage.weather.shortcutDigit, 28, modifiers: .command)
        try await awaitInput("Return to the weather page") { state.page == .weather }
        state.pinned = false
        try await Task.sleep(for: .milliseconds(300))
        guard !panel.isKeyWindow, !panel.canBecomeKey, model.weather.cities.isEmpty, model.weather.city == nil else {
            throw CheckFailure("Weather preview did not release keyboard or clear fixtures")
        }
        let scale = min(frame.width / DeckLayout.dashboard.width, frame.height / DeckLayout.dashboard.height)
        let field = CGPoint(x: frame.width / 2 - 90 * scale, y: frame.height / 2 + 62 * scale)
        if !waitForClick {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(with: type, location: field, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
                else { throw CheckFailure("Local weather click") }
                NSApp.postEvent(event, atStart: false)
            }
        }
        var editor: NSTextView?
        var prefix = ""
        let initialStatus = model.weather.status
        func weatherFailure(_ stage: String) -> CheckFailure {
            let current = panel.firstResponder as? NSTextView
            return CheckFailure("Weather \(stage) (expectedLength=\(prefix.count), length=\(current?.string.count ?? -1), " +
                "pinned=\(state.pinned), key=\(panel.isKeyWindow), editorFocused=\(editor != nil && current === editor), " +
                "loading=\(model.weather.isLoading), results=\(model.weather.cities.count))")
        }
        func beforeReturn(_ stage: String) throws {
            try requireDemo()
            guard state.page == .weather,
                  !model.weather.isLoading, model.weather.cities.isEmpty, model.weather.city == nil,
                  model.weather.status == initialStatus else { throw weatherFailure(stage + " premature search or page change") }
        }
        if waitForClick {
            print("READY: Click the weather city search field within 45 seconds.")
            fflush(stdout)
        }
        let focusDeadline = ContinuousClock.now.advanced(by: .seconds(waitForClick ? 45 : 2))
        var stableSince = ContinuousClock.now
        while true {
            try beforeReturn("focus")
            guard ContinuousClock.now < focusDeadline else { throw weatherFailure("focus timeout") }
            if state.pinned, panel.isKeyWindow, panel.canBecomeKey, let current = panel.firstResponder as? NSTextView,
               current.window === panel, current.isEditable, current.string.isEmpty {
                if editor !== current { editor = current; stableSince = .now }
                if stableSince.duration(to: .now) >= .milliseconds(120) { break }
            } else { editor = nil }
            try await Task.sleep(for: .milliseconds(15))
        }
        guard let editor else { throw weatherFailure("missing editor") }
        for (letter, code) in zip(["h", "a", "n", "g"], [4, 0, 45, 5]) {
            let previous = prefix
            prefix += letter
            try postKey(letter, UInt16(code))
            let deadline = ContinuousClock.now.advanced(by: .seconds(1))
            var matched: ContinuousClock.Instant?
            while true {
                try beforeReturn("typing")
                guard state.pinned, panel.isKeyWindow, panel.canBecomeKey, panel.firstResponder === editor,
                      editor.window === panel, editor.isEditable else { throw weatherFailure("typing lost focus") }
                guard ContinuousClock.now < deadline else { throw weatherFailure("prefix timeout") }
                if editor.string == prefix {
                    if let matched, matched.duration(to: .now) >= .milliseconds(90) { break }
                    if matched == nil { matched = .now }
                } else if matched != nil || editor.string != previous { throw weatherFailure("prefix mismatch") }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        try postKey("\r", 36)
        let submitDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        while true {
            try requireDemo()
            guard state.page == .weather, state.pinned, panel.isKeyWindow,
                  panel.canBecomeKey else { throw weatherFailure("submit lost focus") }
            guard ContinuousClock.now < submitDeadline else { throw weatherFailure("submit timeout") }
            if !model.weather.isLoading, !model.weather.cities.isEmpty {
                guard model.weather.cities.contains(where: { $0.name == "杭州" }) else {
                    throw weatherFailure("incorrect simulated results")
                }
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        try postKey("\u{1b}", 53)
    }
}
