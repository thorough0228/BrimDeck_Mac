import AppKit
import SwiftUI

enum DeckPage: String, CaseIterable {
    // Keep existing ⌘1…⌘6 shortcuts stable independently of the toolbar order.
    case usage, sessions, system, settings, music, transfer, planner, weather, notifications, devices

    var shortcutDigit: String { String(((Self.allCases.firstIndex(of: self) ?? 0) + 1) % 10) }

    var menuTitle: String {
        switch self {
        case .usage: "用量"
        case .sessions: "会话"
        case .system: "系统监控"
        case .settings: "设置"
        case .music: "音乐"
        case .transfer: "中转"
        case .planner: "计划"
        case .weather: "天气"
        case .notifications: "通知"
        case .devices: "设备电量"
        }
    }
}

enum SettingsSection: Hashable {
    case sources, features, about
}

enum PlannerSection: Hashable {
    case events, todos, note
}

/// The compact view derives the destination from the same content it displays.
enum CompactRoute: Equatable {
    case usage(index: Int)
    case sessions
    case notifications
    case planner(date: Date, section: PlannerSection)
    case weather
    case transferFiles
}

enum SystemSection: Hashable {
    case overview, details
}

@MainActor
final class DeckState: ObservableObject {
    @Published var page: DeckPage = .usage
    @Published var settingsSection: SettingsSection = .sources
    @Published var usagePage = 0
    @Published var usageSettingsPage = 0
    @Published var addingAgent = false
    @Published var systemSection: SystemSection = .overview
    @Published var plannerSection: PlannerSection = .events
    @Published var plannerDate: Date
    @Published var inboxFilter = InboxFilter()
    @Published var snoozeID: String?
    @Published var transferSection: TransferSection = .clipboard
    @Published var hoveredPage: DeckPage?
    @Published var pinned = false {
        didSet { if pinned != oldValue { onPinChange() } }
    }
    @Published var expanded = false {
        didSet { if !expanded, hoveredPage != nil { hoveredPage = nil } }
    }
    var wantsKeyboard: Bool { expanded && pinned }
    var onPinChange: () -> Void = {}
    var onClose: () -> Void = {}
    var onCancelSearch: (() -> Void)?
    var onCancelTransfer: (() -> Void)?
    var onPreferences: () -> Void = {}
    weak var sheetHost: NSWindow?
    let navigationViews = NSHashTable<NSView>.weakObjects()
    private(set) var showingSheet = false

    private var lastWaitSeen = Date.distantPast
    private var plannerCalendar: Calendar
    private var localToday: Date

    init(now: Date = Date(), zone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        plannerCalendar = calendar
        let today = calendar.startOfDay(for: now)
        localToday = today
        plannerDate = today
    }

    /// An open "today" follows midnight. An explicitly selected day keeps its
    /// year, month and day when the user travels to a different time zone.
    func refreshPlannerDate(now: Date = Date(), zone: TimeZone = .current) {
        let selected = plannerCalendar.dateComponents([.year, .month, .day], from: plannerDate)
        let followsToday = plannerCalendar.isDate(plannerDate, inSameDayAs: localToday)
        plannerCalendar.timeZone = zone
        localToday = plannerCalendar.startOfDay(for: now)
        let date = followsToday ? localToday : (plannerCalendar.date(from: selected) ?? plannerDate)
        if plannerDate != date { plannerDate = date }
    }

    // Keep page changes local to this display. Page-count reconciliation is also
    // used when an agent is removed on a different display, so it must not pin.
    func selectUsagePage(_ index: Int, count: Int) {
        let next = min(max(index, 0), max(1, count) - 1)
        if usagePage != next { usagePage = next }
    }

    func selectUsageSettingsPage(_ index: Int, count: Int) {
        let next = min(max(index, 0), max(1, count) - 1)
        if usageSettingsPage != next { usageSettingsPage = next }
    }

    func reconcileUsagePages(_ agents: [UsageAgent]) {
        selectUsagePage(usagePage, count: AgentPages(agents, index: usagePage).count)
        selectUsageSettingsPage(usageSettingsPage, count: AgentPages(agents, index: usageSettingsPage, size: 3).count)
    }

    /// Moving between neighbors follows visual order, independent of ⌘1…⌘0.
    func stepPage(by direction: Int) {
        let order = DeckPage.navigationOrder
        guard expanded, !showingSheet, direction == -1 || direction == 1,
              let current = order.firstIndex(of: page), order.indices.contains(current + direction) else { return }
        page = order[current + direction]
    }

    /// Applied before the detail host appears, only for fresh pointer opens.
    /// An explicit page or a transition in reverse must retain its own context.
    func openCompact(_ route: CompactRoute, model: DashboardModel) {
        switch route {
        case let .usage(index):
            selectUsagePage(index, count: AgentPages(model.usageAgents, index: index).count)
            page = .usage
        case .sessions:
            page = .sessions
        case .notifications:
            inboxFilter = InboxFilter()
            snoozeID = nil
            page = .notifications
        case let .planner(date, section):
            plannerDate = plannerCalendar.startOfDay(for: date)
            plannerSection = section
            page = .planner
        case .weather:
            page = .weather
        case .transferFiles:
            transferSection = .files
            page = .transfer
        }
    }

    /// Called only for an explicit edit/add action. Hover and passive updates never claim focus.
    func forInteraction() {
        if expanded && !pinned { pinned = true }
    }

    func present(_ alert: NSAlert, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let host = prepareSheet() else { completion(.cancel); return }
        alert.beginSheetModal(for: host) { [weak self] response in
            self?.finishSheet(response, completion)
        }
    }

    func present(_ panel: NSOpenPanel, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let host = prepareSheet() else { completion(.cancel); return }
        panel.beginSheetModal(for: host) { [weak self] response in
            self?.finishSheet(response, completion)
        }
    }

    func cancelSheet() {
        if showingSheet, let host = sheetHost, let child = host.attachedSheet {
            host.endSheet(child, returnCode: .cancel)
        }
    }

    private func prepareSheet() -> NSWindow? {
        guard expanded, !showingSheet, let host = sheetHost, host.isVisible,
              host.attachedSheet == nil else { return nil }
        forInteraction()
        host.makeKeyAndOrderFront(nil)
        showingSheet = true
        return host
    }

    private func finishSheet(_ response: NSApplication.ModalResponse,
                             _ completion: (NSApplication.ModalResponse) -> Void) {
        showingSheet = false
        guard wantsKeyboard, let host = sheetHost, host.isVisible else {
            completion(.cancel)
            return
        }
        host.makeKeyAndOrderFront(nil)
        completion(response)
    }

    /// Only a fresh opening may surface a pending request. Pinning and reversing a
    /// close must preserve the page the user was reading.
    func selectPage(requested: DeckPage?, latestWait: Date?, reopening: Bool) {
        if let requested {
            if page != requested { page = requested }
        } else if !expanded, !reopening, let latestWait, latestWait > lastWaitSeen {
            if page != .sessions { page = .sessions }
            lastWaitSeen = latestWait
        }
    }
}
