import AppKit
import ServiceManagement

@MainActor
private final class MenuCommand: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, checked: Bool = false, key: String = "", run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(invoke), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
    }

    required init(coder: NSCoder) { fatalError("MenuCommand does not use a nib") }

    @objc private func invoke() { run() }
}

@MainActor
final class DeckApplication: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = DashboardModel()
    private let shortcut = GlobalShortcut()
    private var shortcutReady = false
    private var panels: [IslandWindow] = []
    private var screens: [NSScreen] = []
    private var statusItem: NSStatusItem!
    private let defaults = UserDefaults.standard
    private var hidden = false
    private var pendingInboxOpen = false
    private var rebuildTask: Task<Void, Never>?
    private var followTask: Task<Void, Never>?
    private var displays: [NSScreen] = []
    private var policy: DisplayPolicy {
        .stored(defaults.string(forKey: "shell.displayPolicy"), legacyAll: defaults.bool(forKey: "shell.allScreens"))
    }
    private var speed: HoverSpeed {
        HoverSpeed(rawValue: defaults.integer(forKey: "shell.hoverDelayMS")) ?? .normal
    }
    private var style: DeckStyle {
        DeckStyle(rawValue: defaults.string(forKey: "shell.style") ?? "") ?? .automatic
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // This delegate is created only by the normal application path, never by CLI checks.
        SystemAlerts.install { [weak self] in
            self?.pendingInboxOpen = true
            self?.openInboxIfReady()
        }
    }

    private func openInboxIfReady() {
        guard pendingInboxOpen, !panels.isEmpty else { return }
        pendingInboxOpen = false
        toggleSheet(.notifications)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["shell.hover": true, "shell.followCompact": true])
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "MacDeck")
            ?? NSImage(systemSymbolName: "gauge.medium", accessibilityDescription: "MacDeck")
        statusItem.button?.image = image
        if image == nil { statusItem.button?.title = "M" }
        statusItem.button?.toolTip = "MacDeck"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        shortcutReady = shortcut.register { [weak self] in self?.toggleSheet() }
        model.transfer.useStandardPreferences()
        model.start()
        rebuildPanels()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(queueRebuild), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        SystemAlerts.uninstall()
        rebuildTask?.cancel()
        followTask?.cancel()
        shortcut.unregister()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for panel in panels { panel.stop() }
        model.stop()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard statusItem != nil else { return }
        queueRebuild()
    }

    @objc private func queueRebuild() {
        followTask?.cancel()
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            self?.rebuildPanels()
        }
    }

    @objc private func spaceChanged() {
        for panel in panels { panel.collapse(immediate: true) }
    }

    private func rebuildPanels() {
        let old = panels
        panels = []
        for panel in old {
            panel.visibilityChanged = {}
            panel.stop()
        }
        displays = NSScreen.screens
        screens = policy.indices(in: displays.map(\.frame), pointer: NSEvent.mouseLocation).map { displays[$0] }
        for screen in screens {
            let panel = IslandWindow(model: model, layout: DeckLayout(screen: screen, style: style))
            panel.state.onPreferences = { [weak self] in self?.statusItem.button?.performClick(nil) }
            panels.append(panel)
            panel.visibilityChanged = { [weak self] in self?.updateDemand() }
        }
        configurePanels()
        openInboxIfReady()
    }

    private func updateDemand() {
        model.setVisible(panels.contains { $0.state.expanded })
    }

    private func configurePanels() {
        followTask?.cancel()
        followTask = nil
        if policy == .pointer && !hidden && displays.count > 1 {
            // Only follow across displays. Pinning keeps the same panel in place until released.
            followPointer()
            followTask = Task { [weak self] in
                var last: CGPoint?
                var delay = 350
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(delay), tolerance: .milliseconds(50)) }
                    catch { return }
                    guard let self, let panel = self.panels.first else { return }
                    if panel.state.pinned {
                        last = nil
                        delay = 800
                        continue
                    }
                    let point = NSEvent.mouseLocation
                    if point == last {
                        delay = 650
                    } else {
                        last = point
                        delay = 350
                        self.followPointer(at: point)
                    }
                }
            }
        }
        for (screen, panel) in zip(screens, panels) {
            configure(panel, on: screen)
        }
        updateDemand()
    }

    private func configure(_ panel: IslandWindow, on screen: NSScreen) {
        if hidden && panel.temporary { return }
        panel.configure(DeckLayout(screen: screen, style: style),
                        hover: defaults.bool(forKey: "shell.hover"),
                        passThrough: defaults.bool(forKey: "shell.passThrough"), hidden: hidden, speed: speed,
                        followCompact: defaults.bool(forKey: "shell.followCompact"))
    }

    private func followPointer(at point: CGPoint = NSEvent.mouseLocation) {
        guard let panel = panels.first, !panel.state.pinned, let current = screens.first else { return }
        guard !current.frame.contains(point), let next = displays.first(where: { $0.frame.contains(point) }) else { return }
        screens[0] = next
        configure(panel, on: next)
    }

    private func toggleSheet(_ page: DeckPage? = nil, sources: Bool = false) {
        let pointer = NSEvent.mouseLocation
        if hidden, let temporary = panels.first(where: { $0.temporary }) {
            guard !temporary.state.showingSheet else { return }
            if page == nil { temporary.collapse(); return }
        }
        if !hidden && policy == .pointer { followPointer(at: pointer) }
        let index = screens.firstIndex { $0.frame.contains(pointer) } ?? 0
        guard panels.indices.contains(index) else { return }
        let panel = panels[index]
        guard !panel.state.showingSheet else { return }
        if sources && panel.state.settingsSection != .sources { panel.state.settingsSection = .sources }
        if sources && panel.state.addingAgent { panel.state.addingAgent = false }
        if hidden, let screen = displays.first(where: { $0.frame.contains(pointer) }) ?? screens.first {
            let layout = DeckLayout(screen: screen, style: style)
            IslandWindow.presentTemporarily(panel, among: panels, on: layout, page: page)
        } else if page == nil && panel.state.expanded { panel.collapse() }
        else { panel.expand(pinned: true, page: page) }
    }

    private func option(_ title: String, _ key: String) -> NSMenuItem {
        let enabled = defaults.bool(forKey: key)
        return MenuCommand(title, checked: enabled) { [weak self] in
            guard let self else { return }
            self.defaults.set(!enabled, forKey: key)
            self.configurePanels()
        }
    }

    private func changeLoginItem() {
        do {
            let service = SMAppService.mainApp
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法更改登录项"
            alert.informativeText = "请先将 MacDeck.app 移到“应用程序”文件夹。\n\(error.localizedDescription)"
            alert.runModal()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "13"
        menu.addItem(withTitle: "MacDeck   \(version) (\(build))", action: nil, keyEquivalent: "")
        let hint = shortcutReady ? "展开或收起面板    ⌃⌥D" : "展开或收起面板（⌃⌥D 不可用）"
        menu.addItem(MenuCommand(hint) { [weak self] in self?.toggleSheet() })
        let pages = NSMenuItem(title: "打开页面", action: nil, keyEquivalent: "")
        let destinations = NSMenu()
        for page in DeckPage.allCases {
            destinations.addItem(MenuCommand(page.menuTitle, key: page.shortcutDigit) { [weak self] in
                self?.toggleSheet(page)
            })
        }
        pages.submenu = destinations
        menu.addItem(pages)
        menu.addItem(MenuCommand("集成设置…", key: ",") { [weak self] in self?.toggleSheet(.settings, sources: true) })
        menu.addItem(MenuCommand(hidden ? "显示灵动岛" : "临时隐藏灵动岛") { [weak self] in
            self?.hidden.toggle()
            self?.configurePanels()
        })
        menu.addItem(.separator())
        let appearance = NSMenuItem(title: "收起样式", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for value in DeckStyle.allCases {
            sub.addItem(MenuCommand(value.rawValue, checked: value == style) { [weak self] in
                self?.defaults.set(value.rawValue, forKey: "shell.style")
                self?.configurePanels()
            })
        }
        appearance.submenu = sub
        menu.addItem(appearance)
        let summary = NSMenuItem(title: "胶囊右侧内容", action: nil, keyEquivalent: "")
        let choices = NSMenu()
        for value in CompactChoice.allCases {
            choices.addItem(MenuCommand(value.rawValue, checked: value == model.compactChoice) { [weak self] in
                self?.model.compactChoice = value
            })
        }
        summary.submenu = choices
        menu.addItem(summary)
        menu.addItem(option("跟随胶囊内容打开", "shell.followCompact"))
        menu.addItem(option("悬停展开", "shell.hover"))
        let response = NSMenuItem(title: "悬停响应速度", action: nil, keyEquivalent: "")
        let speeds = NSMenu()
        for value in HoverSpeed.allCases {
            speeds.addItem(MenuCommand("\(value.title)（\(value.rawValue) 毫秒）", checked: value == speed) { [weak self] in
                self?.defaults.set(value.rawValue, forKey: "shell.hoverDelayMS")
                self?.configurePanels()
            })
        }
        response.submenu = speeds
        menu.addItem(response)
        menu.addItem(option("收起时鼠标穿透", "shell.passThrough"))
        let display = NSMenuItem(title: "显示器", action: nil, keyEquivalent: "")
        let modes = NSMenu()
        for value in DisplayPolicy.allCases {
            modes.addItem(MenuCommand(value.title, checked: value == policy) { [weak self] in
                guard let self, value != self.policy else { return }
                self.defaults.set(value.rawValue, forKey: "shell.displayPolicy")
                self.defaults.set(value == .all, forKey: "shell.allScreens")
                self.rebuildPanels()
            })
        }
        display.submenu = modes
        menu.addItem(display)
        if Bundle.main.bundleURL.pathExtension == "app" {
            let status = SMAppService.mainApp.status
            let title = status == .requiresApproval ? "登录时启动（等待系统批准）" : "登录时启动"
            menu.addItem(MenuCommand(title, checked: status == .enabled) { [weak self] in self?.changeLoginItem() })
        }
        menu.addItem(.separator())
        menu.addItem(MenuCommand("演示数据（仅本次运行）", checked: model.isDemo) { [weak self] in
            self?.model.isDemo.toggle()
        })
        menu.addItem(MenuCommand("退出 MacDeck", key: "q") { NSApp.terminate(nil) })
    }
}
