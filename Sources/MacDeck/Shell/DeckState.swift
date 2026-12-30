import SwiftUI

enum DeckPage: String, CaseIterable {
    case usage, sessions, system, settings, music, transfer, today

    var menuTitle: String {
        switch self {
        case .usage: "用量"
        case .sessions: "会话"
        case .system: "系统"
        case .settings: "设置"
        case .music: "音乐"
        case .transfer: "中转"
        case .today: "今日"
        }
    }
}

enum SettingsSection: Hashable {
    case sources, features, about
}

enum TodaySection: Hashable {
    case calendar, weather, notifications
}

enum SystemSection: Hashable {
    case overview, details, devices
}

@MainActor
final class DeckState: ObservableObject {
    @Published var page: DeckPage = .usage
    @Published var settingsSection: SettingsSection = .sources
    @Published var systemSection: SystemSection = .overview
    @Published var todaySection: TodaySection = .calendar
    @Published var pinned = false {
        didSet { if pinned != oldValue { onPinChange() } }
    }
    @Published var expanded = false
    var wantsKeyboard: Bool { expanded && pinned }
    var onPinChange: () -> Void = {}
    var onClose: () -> Void = {}
    var onPreferences: () -> Void = {}

    private var lastWaitSeen = Date.distantPast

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
