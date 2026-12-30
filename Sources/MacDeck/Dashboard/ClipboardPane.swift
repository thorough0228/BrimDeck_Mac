import SwiftUI
import ImageIO

struct ClipboardPane: View {
    @ObservedObject var transfer: TransferModel
    @ObservedObject var state: DeckState
    let clear: () -> Void
    @State private var query = ""
    @State private var favoritesOnly = false
    @State private var editing = false
    @FocusState private var focused: Bool

    var body: some View {
        let items = transfer.matches(query, favoritesOnly: favoritesOnly)
        return TransferRows(items: items, filter: (favoritesOnly ? "1" : "0") + query) {
            search
            TransferButton(title: "仅收藏", icon: favoritesOnly ? "star.fill" : "star",
                           tint: favoritesOnly ? Ink.amber : nil) { favoritesOnly.toggle() }
                .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
            TransferButton(title: "清空", icon: "trash", action: clear)
                .disabled(transfer.clips.isEmpty)
                .help("清空全部历史，包括收藏和未显示的结果")
        } row: { item in
            clipRow(item)
        }
        .overlay(alignment: .bottom) {
            if items.isEmpty { empty.frame(height: 198) }
        }
        .onChange(of: state.pinned) { _, pinned in
            if !pinned { focused = false; editing = false }
        }
    }

    private var search: some View {
        HStack(spacing: 7) {
            if editing {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                TextField("搜索文字或图片", text: $query)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .task {
                        await Task.yield()
                        if state.pinned && !Task.isCancelled { focused = true }
                    }
                    .onSubmit { focused = false }
                    .onChange(of: focused) { _, active in
                        if !active { editing = false }
                    }
            } else {
                Button {
                    state.pinned = true
                    editing = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                        Text(query.isEmpty ? "搜索文字或图片" : query)
                            .lineLimit(1).foregroundStyle(query.isEmpty ? Ink.muted : .white)
                    }
                    .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel("搜索剪贴板")
            }
            if !query.isEmpty {
                GlyphButton(icon: "xmark.circle.fill", title: "清除搜索") { query = "" }
            }
        }
        .padding(.leading, 10)
        .frame(maxWidth: .infinity).frame(height: 30)
        .background(Ink.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? Ink.mint : Ink.rule).allowsHitTesting(false))
    }

    private var empty: some View {
        let filtered = !query.isEmpty || favoritesOnly
        return VStack(spacing: 10) {
            Image(systemName: filtered ? "magnifyingglass" : "doc.on.clipboard")
                .font(.system(size: 25, weight: .medium)).foregroundStyle(Ink.mint)
            Text(filtered ? "没有匹配的记录" : transfer.isDemo ? "演示记录已清空" : transfer.monitoring ? "等待新的复制内容" : "剪贴板历史已关闭")
                .font(.system(size: 16, weight: .semibold))
            if filtered {
                TransferButton(title: "重置筛选", icon: "arrow.counterclockwise", tint: Ink.mint) {
                    query = ""
                    favoritesOnly = false
                }
            } else if !transfer.isDemo {
                Text(transfer.monitoring ? "复制文字或图片后，新记录会出现在这里。" : "点“收录当前”保存一项文字或图片，或开启历史，自动记录之后复制的内容。")
                    .foregroundStyle(Ink.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).card(tint: Ink.mint)
    }

    private func clipRow(_ item: ClipRecord) -> some View {
        let preview = HStack(spacing: 10) {
            ClipPreview(payload: item.payload)
            Text(verbatim: item.preview)
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(DeckClock.stamp(item.createdAt, now: Date())).monospacedDigit()
                .font(.system(size: 11)).foregroundStyle(Ink.muted).fixedSize()
            Image(systemName: transfer.isDemo ? "lock" : "doc.on.doc").frame(width: 20)
        }.padding(.horizontal, 8).frame(height: 37)
        return HStack(spacing: 5) {
            if transfer.isDemo {
                preview.foregroundStyle(Ink.muted)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("演示预览，无法拷贝，" + item.preview)
                    .help("演示中不会写入剪贴板")
            } else {
                Button { transfer.copyClip(item.id) } label: { preview }
                    .buttonStyle(DeckButtonStyle(tint: Ink.mint))
                    .accessibilityLabel("复制，" + item.preview)
                    .help("点击复制 · " + item.preview)
            }
            Button { transfer.toggleFavorite(item.id) } label: {
                Image(systemName: item.favorite ? "star.fill" : "star").frame(width: 28, height: 28)
            }
            .buttonStyle(DeckButtonStyle(tint: Ink.amber, active: item.favorite))
            .accessibilityLabel(item.favorite ? "取消收藏" : "收藏")
            .help(item.favorite ? "取消收藏" : "收藏")
            GlyphButton(icon: "xmark", title: "移除此条记录") { transfer.removeClip(item.id) }
        }
        .padding(.horizontal, 7).frame(height: 45).card()
    }
}

private struct ClipPreview: View {
    let payload: ClipPayload

    var body: some View {
        Group {
            if case .png(let data) = payload {
                if let image = thumbnail(data) {
                    Image(decorative: image, scale: 2).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(Ink.blue)
                }
            } else {
                Image(systemName: "text.alignleft").foregroundStyle(Ink.mint)
            }
        }
        .frame(width: 36, height: 27)
        .background(Ink.mint.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }

    private func thumbnail(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 96
        ] as CFDictionary)
    }
}
