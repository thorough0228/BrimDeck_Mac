import Foundation

struct InboxFilter: Equatable {
    enum Kind: String, CaseIterable {
        case all = "全部", sessions = "会话", planner = "日程", timer = "计时"

        func includes(_ item: InboxItem) -> Bool {
            switch self {
            case .all: true
            case .sessions: item.isSession
            case .planner: item.planDate != nil
            case .timer: !item.isSession && item.planDate == nil
            }
        }
    }

    var kind = Kind.all
    var query = ""
    var unreadOnly = false

    private var terms: [Substring] { query.split(whereSeparator: \.isWhitespace) }
    var active: Bool { kind != .all || unreadOnly || !terms.isEmpty }

    func matches(_ items: [InboxItem]) -> [InboxItem] {
        let words = terms.map(String.init)
        return items.filter { item in
            kind.includes(item) && (!unreadOnly || !item.isRead) && words.allSatisfy {
                item.title.localizedStandardContains($0) || item.detail.localizedStandardContains($0)
            }
        }
    }
}

/// Snapshot the matched IDs before confirming a destructive action. Late rows
/// and other screens' filters must never extend the original selection.
struct InboxResults {
    let rows: [InboxItem]
    let unread: Set<String>
    let read: Set<String>
    let scope: String
    static let pageSize = 4

    init(items: [InboxItem], filter: InboxFilter) {
        rows = filter.matches(items)
        unread = Set(rows.filter { !$0.isRead }.map(\.id))
        read = Set(rows.filter(\.isRead).map(\.id))
        scope = filter.active ? "筛选结果" : "全部通知"
    }

    var last: Int { max(0, rows.count - 1) / Self.pageSize }

    // A postponed occurrence may return with the same ID and a new timestamp.
    // Also preserve anything edited or newly marked unread during confirmation.
    func clearable(in current: [InboxItem]) -> Set<String> {
        let previous = Dictionary(rows.filter(\.isRead).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Set(current.compactMap { previous[$0.id] == $0 ? $0.id : nil })
    }

    func page(_ index: Int) -> ArraySlice<InboxItem> {
        rows.dropFirst(max(0, min(last, index)) * Self.pageSize).prefix(Self.pageSize)
    }
}
