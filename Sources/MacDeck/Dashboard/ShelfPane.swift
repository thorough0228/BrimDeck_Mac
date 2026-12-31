import SwiftUI

struct ShelfPane: View {
    @ObservedObject var transfer: TransferModel
    @ObservedObject var session: TransferSession
    let items: [ShelfEntry]

    var body: some View {
        TransferRows(session: session, items: items, file: true) {
            toolbar
        } row: { entry in
            ShelfRow(transfer: transfer, session: session, entry: entry)
        } empty: {
            let filtered = session.filesFiltered
            VStack(spacing: 11) {
                Image(systemName: filtered ? "magnifyingglass" : "tray.and.arrow.down")
                    .foregroundStyle(Ink.blue).font(.system(size: 27, weight: .medium))
                Text(filtered ? "没有匹配的引用" : transfer.isDemo ? "演示引用已清空" : "将文件或文件夹拖到面板")
                    .font(.system(size: 16, weight: .semibold))
                if filtered {
                    TransferButton(title: "重置筛选", icon: "arrow.counterclockwise", tint: Ink.blue) {
                        session.query = ""
                        session.fileFilter = .all
                        session.layer = .list
                    }
                } else {
                    Text(transfer.isDemo ? "退出演示后可添加和拖出文件。" : "也可以拖到收起的灵动岛。最多暂存 64 项，移除引用不会删除原件。")
                        .foregroundStyle(Ink.muted)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).card(tint: Ink.blue)
        }
    }

    @ViewBuilder private var toolbar: some View {
        let chosen = session.selected
        let all = !items.isEmpty && chosen.count == items.count
        TransferButton(title: all ? "取消全选" : "全选", icon: all ? "checkmark.square.fill" : "square",
                       tint: all ? Ink.mint : nil) {
            session.toggleAll()
        }.fixedSize().disabled(items.isEmpty).help("选择所有匹配页中的引用")
        if chosen.isEmpty {
            TransferButton(title: session.filesFiltered ? "清空匹配" : "清空", icon: "trash") {
                session.requestRemoval()
            }.fixedSize().disabled(items.isEmpty).help("移除当前匹配的引用，保留原件")
        } else {
            Text("已选 \(chosen.count)").foregroundStyle(Ink.muted).monospacedDigit().fixedSize()
            GlyphButton(icon: "doc.on.doc", title: "拷贝所选引用") {
                session.copySelection()
            }.disabled(transfer.isDemo || chosen.contains { !$0.available })
            TransferButton(title: "移除所选", icon: "minus.circle") {
                session.requestRemoval(selectedOnly: true)
            }.fixedSize().help("仅移除所选引用，保留原件")
        }
    }
}

private struct ShelfRow: View {
    let transfer: TransferModel
    @ObservedObject var session: TransferSession
    let entry: ShelfEntry

    var body: some View {
        let id = entry.id
        let chosen = session.selection.contains(id)
        let targets = session.targets(for: id)
        let ids = targets.map(\.id)
        let displayURLs = transfer.isDemo || targets.contains { !$0.available } ? [] : targets.map(\.url)
        let name = entry.url.lastPathComponent
        return HStack(spacing: 5) {
            Button {
                if chosen { session.selection.remove(id) } else { session.selection.insert(id) }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: chosen ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14)).foregroundStyle(chosen ? Ink.mint : Ink.muted)
                    Image(systemName: entry.isDirectory ? "folder.fill" : "doc.fill")
                        .font(.system(size: 16)).foregroundStyle(entry.isDirectory ? Ink.blue : Ink.purple)
                        .frame(width: 22)
                    Text(verbatim: name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(entry.available ? .white : Ink.muted)
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !entry.available {
                        Label("已失效", systemImage: "exclamationmark.triangle")
                            .font(.system(size: 11)).foregroundStyle(Ink.amber).fixedSize()
                    }
                }.padding(.horizontal, 8).frame(height: 37)
            }
            .buttonStyle(DeckButtonStyle(tint: Ink.mint))
            .accessibilityAddTraits(chosen ? .isSelected : [])
            .help(entry.available ? "点按选择 · 从右侧把手拖出" : "原件已移动、被替换或无法访问，请重新添加")
            GlyphButton(icon: "doc.on.doc", title: "拷贝此项引用") { [weak transfer] in
                transfer?.copyFiles([id])
            }.disabled(transfer.isDemo || !entry.available)
            GlyphButton(icon: "info.circle", title: "查看文件详情") { [weak session] in
                session?.detail(id, file: true)
            }
            GlyphButton(icon: "magnifyingglass", title: "在 Finder 中显示") { [weak transfer] in
                transfer?.revealFile(id)
            }.disabled(transfer.isDemo || !entry.available)
            GlyphButton(icon: "xmark", title: "移除引用，保留原件") { [weak transfer] in transfer?.removeFile(id) }
            FileDragHandle(urls: displayURLs, resolve: { [weak session, weak transfer] in
                guard let session, let transfer, session.canDrag(id, ids: ids) else { return [] }
                return transfer.dragURLs(ids)
            })
            .frame(width: 30, height: 30)
            .opacity(displayURLs.isEmpty ? 0 : 1)
            .overlay {
                if displayURLs.isEmpty {
                    Image(systemName: "line.3.horizontal").foregroundStyle(Ink.muted.opacity(0.4))
                        .allowsHitTesting(false)
                }
            }
            .help(displayURLs.isEmpty ? "演示或失效引用不能拖出" : "拖出 \(ids.count) 项副本")
        }
        .padding(.horizontal, 7).frame(height: 45)
        .card(tint: chosen ? Ink.mint : entry.available ? .clear : Ink.amber)
    }
}
