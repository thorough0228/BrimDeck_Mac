import Foundation

@MainActor
enum TransferSessionChecks {
    private final class Board: TransferPasteboard {
        let access = BoardAccess.allowed
        var changeCount = 0
        var text = ""
        func capture() throws -> ClipPayload? { .text(text) }
        func write(_ payload: ClipPayload) -> Bool { false }
        func writeFiles(_ urls: [URL]) -> Bool { false }
    }

    static func run() -> [String] {
        var failures: [String] = []
        func check(_ passed: Bool, _ message: String) {
            if !passed { failures.append("中转 · " + message) }
        }
        let board = Board()
        var now = Date(timeIntervalSince1970: 1700000000)
        let transfer = TransferModel(device: board, now: { now }, frontmostID: { "app.macdeck.sample" }, reveal: { _ in })
        let model = DashboardModel(agenda: AgendaModel(), weather: WeatherModel(), inbox: InboxModel(), transfer: transfer)
        transfer.start()
        defer { model.stop() }
        let a = DeckState(), b = DeckState()
        for state in [a, b] { state.page = .transfer; state.expanded = true }
        let first = model.transferSession(for: a)
        let second = model.transferSession(for: b)
        check(first !== second && model.transferSession(for: a) === first, "按屏状态不独立")
        func capture(_ text: String) {
            board.text = text
            board.changeCount += 1
            transfer.captureNow()
        }
        capture("other")
        capture("group A")
        capture("group B")
        first.beginSearch()
        first.query = "group"
        second.query = "other"
        check(a.pinned && first.editing && first.clips.count == 2 && second.clips.count == 1, "输入或筛选串屏")
        a.onCancelTransfer?()
        check(!first.editing && first.query == "group" && a.expanded, "退出编辑时丢失关键词")
        guard let original = first.clips.first else { return failures + ["中转 · 缺少合成数据"] }
        first.detail(original.id, file: false)
        check(first.showingDetail, "无法进入详情")
        a.onCancelTransfer?()
        check(!first.showingDetail && first.query == "group", "详情返回丢失筛选")
        first.requestRemoval()
        transfer.toggleFavorite(original.id)
        capture("group C")
        first.confirmRemoval()
        check(transfer.clips.map(\.preview) == ["group C", "group B", "other"], "清空波及隐藏、新增或修订后的记录")
        first.requestRemoval()
        first.query = "other"
        first.confirmRemoval()
        check(transfer.clips.count == 3, "条件变化后旧确认仍生效")
        a.onCancelTransfer?()
        check(first.query.isEmpty && a.onCancelTransfer == nil && a.expanded, "清空查询后取消回调未释放")
        first.detail(original.id, file: false)
        now.addTimeInterval(3601)
        transfer.expire()
        check(first.clips.isEmpty && transfer.clips.isEmpty, "过期内容仍可查询")
        capture("synthetic private")
        first.query = "private"
        first.requestRemoval()
        model.isDemo = true
        first.confirmRemoval()
        check(first.query.isEmpty && second.query.isEmpty && first.isList && !first.showingDetail &&
              a.onCancelTransfer == nil && b.onCancelTransfer == nil, "演示保留真实状态")
        first.query = "mint"
        first.kind = .code
        first.favoritesOnly = true
        check(first.clips.count == 1 && first.clips.first?.kind == .code, "类型与关键词、收藏未相交")
        first.kind = .image
        check(first.clips.isEmpty, "类型未生效")
        first.reset()
        first.query = "设计"
        a.transferSection = .files
        check(first.hasKeyword && !first.clips.isEmpty && first.files.count == 2, "切换子页丢失共用搜索")
        first.toggleAll()
        first.fileFilter = .folders
        check(first.selected.count == 1 && first.selected.first?.isDirectory == true, "筛选后仍选中隐藏文件")
        first.fileFilter = .all
        check(first.selection.count == 1, "放宽筛选时恢复了隐藏选项")
        if let entry = first.selected.first {
            check(first.targets(for: entry.id).count == 1 && !first.canDrag(entry.id, ids: [entry.id]), "演示拖出或选择异常")
        }
        let total = transfer.files.count
        first.requestRemoval(selectedOnly: true)
        a.onCancelTransfer?()
        first.confirmRemoval()
        check(transfer.files.count == total, "取消确认后仍删除")
        first.requestRemoval(selectedOnly: true)
        first.confirmRemoval()
        check(transfer.files.count == total - 1 && first.files.count == 1, "删除所选波及未选择引用")
        first.requestRemoval()
        first.confirmRemoval()
        check(transfer.files.count == total - 2 && first.files.isEmpty, "清空匹配波及不可见引用")
        first.query = ""
        first.fileFilter = .unavailable
        check(!first.files.isEmpty && first.files.allSatisfy { !$0.available }, "失效筛选异常")
        first.toggleAll()
        first.requestRemoval()
        a.expanded = false
        check(first.isList && first.selection.isEmpty && a.onCancelTransfer == nil && first.fileFilter == .all, "收起后残留确认")
        second.query = "mint"
        second.beginSearch()
        b.page = .usage
        check(!second.editing && second.query.isEmpty && b.onCancelTransfer == nil, "离开中转未释放输入")
        model.isDemo = false
        check(transfer.clips.map(\.preview) == ["synthetic private"] && first.query.isEmpty, "演示污染原记录")
        check(ClipPreview.swatch("#ABC") != nil && ClipPreview.swatch("#61E6BDFF") != nil &&
              ClipPreview.swatch("#XYZ") == nil, "色块解析异常")
        weak var released: TransferSession?
        autoreleasepool {
            let temporary = DeckState()
            released = model.transferSession(for: temporary)
            model.watchDashboard(temporary, mounted: false)
        }
        check(released == nil, "卸载窗口后仍持有中转状态")
        return failures
    }
}
