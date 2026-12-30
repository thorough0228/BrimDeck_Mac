import SwiftUI

struct ShelfPane: View {
    @ObservedObject var transfer: TransferModel
    let clear: () -> Void
    @State private var selection = Set<UUID>()

    private var selected: [ShelfEntry] { transfer.files.filter { selection.contains($0.id) } }

    var body: some View {
        Group {
            if transfer.files.isEmpty {
                VStack(spacing: 11) {
                    Image(systemName: "tray.and.arrow.down").foregroundStyle(Ink.blue)
                        .font(.system(size: 27, weight: .medium))
                    Text(transfer.isDemo ? "演示引用已清空" : "将文件或文件夹拖到面板")
                        .font(.system(size: 16, weight: .semibold))
                    Text(transfer.isDemo ? "退出演示后可添加和拖出文件。" : "也可以拖到收起的灵动岛。最多暂存 64 项，移除引用不会删除原件。")
                        .foregroundStyle(Ink.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).card(tint: Ink.blue)
            } else {
                TransferRows(items: transfer.files) { toolbar } row: { entry in
                    fileRow(entry)
                }
            }
        }
        .onChange(of: transfer.files.map(\.id)) { _, ids in
            selection.formIntersection(ids)
        }
        .onAppear {
            if !transfer.isDemo { transfer.refreshFiles() }
        }
    }

    private var toolbar: some View {
        let chosen = selected
        let all = chosen.count == transfer.files.count
        return Group {
            TransferButton(title: all ? "取消全选" : "全选", icon: all ? "checkmark.square.fill" : "square") {
                selection = all ? [] : Set(transfer.files.map(\.id))
            }
            if chosen.isEmpty {
                Text(transfer.isDemo ? "演示引用仅供预览" : "拖入添加 · 按住右侧把手拖出")
                    .foregroundStyle(Ink.muted).font(.system(size: 11.5)).lineLimit(1)
                Spacer(minLength: 1)
            } else {
                Text("已选 \(chosen.count) 项").foregroundStyle(Ink.muted).lineLimit(1)
                Spacer(minLength: 1)
                TransferButton(title: "拷贝引用", icon: "doc.on.doc", tint: Ink.mint) {
                    transfer.copyFiles(chosen.map(\.id))
                }
                .disabled(transfer.isDemo || chosen.contains { !$0.available })
                TransferButton(title: "移除所选", icon: "minus.circle") {
                    if all { clear(); return }
                    for entry in chosen { transfer.removeFile(entry.id) }
                    selection.removeAll()
                }.help("仅移除所选引用，保留原件")
            }
            TransferButton(title: "清空", icon: "trash", action: clear)
        }
    }

    private func fileRow(_ entry: ShelfEntry) -> some View {
        let chosen = selection.contains(entry.id)
        let targets = chosen ? selected : [entry]
        let ids = targets.map(\.id)
        let displayURLs = transfer.isDemo || targets.contains { !$0.available } ? [] : targets.map(\.url)
        let name = entry.url.lastPathComponent
        return HStack(spacing: 5) {
            Button {
                if chosen { selection.remove(entry.id) } else { selection.insert(entry.id) }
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
            .help(entry.available ? entry.url.path : "原件已移动、被替换或无法访问，请重新添加")
            GlyphButton(icon: "doc.on.doc", title: "拷贝此项引用") {
                transfer.copyFiles([entry.id])
            }.disabled(transfer.isDemo || !entry.available)
            GlyphButton(icon: "magnifyingglass", title: "在 Finder 中显示") {
                transfer.revealFile(entry.id)
            }.disabled(transfer.isDemo || !entry.available)
            GlyphButton(icon: "xmark", title: "移除引用，保留原件") { transfer.removeFile(entry.id) }
            FileDragHandle(urls: displayURLs, resolve: { transfer.dragURLs(ids) })
                .frame(width: 30, height: 30)
                .opacity(displayURLs.isEmpty ? 0 : 1)
                .overlay {
                    if displayURLs.isEmpty {
                        Image(systemName: "line.3.horizontal").foregroundStyle(Ink.muted.opacity(0.4))
                    }
                }
                .help(displayURLs.isEmpty ? "演示或失效引用不能拖出" : "拖出 \(ids.count) 项副本")
        }
        .padding(.horizontal, 7).frame(height: 45)
        .card(tint: chosen ? Ink.mint : entry.available ? .clear : Ink.amber)
    }
}
