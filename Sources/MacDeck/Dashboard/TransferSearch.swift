import SwiftUI

extension ClipKind {
    var label: String {
        switch self {
        case .text: "文字"
        case .link: "链接"
        case .code: "代码"
        case .color: "颜色"
        case .image: "图片"
        }
    }

    var icon: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .color: "paintpalette"
        case .image: "photo"
        }
    }
}

extension ShelfFilter {
    var label: String {
        switch self {
        case .all: "全部类型"
        case .files: "文件"
        case .folders: "文件夹"
        case .unavailable: "已失效"
        }
    }

    var icon: String {
        switch self {
        case .all: "square.grid.2x2"
        case .files: "doc"
        case .folders: "folder"
        case .unavailable: "exclamationmark.triangle"
        }
    }
}

struct TransferRows<Item: Identifiable, Actions: View, Row: View, Empty: View>: View {
    @ObservedObject var session: TransferSession
    let items: [Item]
    let file: Bool
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let empty: () -> Empty

    var body: some View {
        let page = file ? $session.filePage : $session.clipPage
        let last = max(0, items.count - 1) / 4
        let index = min(page.wrappedValue, last)
        return VStack(spacing: 8) {
            HStack(spacing: 5) {
                if case .filters = session.layer {
                    options
                } else {
                    TransferSearch(session: session)
                    let label = file ? session.fileFilter.label : session.kind?.label ?? "全部类型"
                    let active = file ? session.fileFilter != .all : session.kind != nil
                    TransferButton(title: label, icon: "line.3.horizontal.decrease.circle",
                                   tint: active ? Ink.mint : nil) { session.layer = .filters }
                        .fixedSize().help("按类型筛选")
                    actions()
                    PageStepper(page: page, last: last)
                }
            }.frame(height: 30)
            VStack(spacing: 6) {
                if items.isEmpty { empty() }
                ForEach(items.dropFirst(index * 4).prefix(4)) { item in
                    row(item).frame(height: 45)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onChange(of: last) { _, limit in
            if page.wrappedValue > limit { page.wrappedValue = limit }
        }
    }

    @ViewBuilder private var options: some View {
        GlyphButton(icon: "chevron.left", title: "返回搜索") { session.layer = .list }
        if file {
            ForEach(ShelfFilter.allCases, id: \.self) { filter in
                option(filter.label, filter.icon, session.fileFilter == filter) { session.fileFilter = filter }
            }
        } else {
            option("全部", "square.grid.2x2", session.kind == nil) { session.kind = nil }
            ForEach(ClipKind.allCases, id: \.self) { kind in
                option(kind.label, kind.icon, session.kind == kind) { session.kind = kind }
            }
        }
    }

    private func option(_ name: String, _ icon: String, _ active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            session.layer = .list
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(name)
            }.font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity, minHeight: 29)
        }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: active))
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct TransferSearch: View {
    @ObservedObject var session: TransferSession
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 5) {
            if session.editing {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                TextField("搜索中转", text: $session.query)
                    .autocorrectionDisabled().textFieldStyle(.plain)
                    .focused($focused)
                    .task {
                        await Task.yield()
                        if session.editing && !Task.isCancelled { focused = true }
                    }
                    .onSubmit { session.editing = false }
                    .onChange(of: focused) { _, active in
                        if !active && session.editing { session.editing = false }
                    }
            } else {
                Button { session.beginSearch() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                        if session.query.isEmpty {
                            ViewThatFits(in: .horizontal) {
                                Text("搜索剪贴板和文件").fixedSize()
                                Text("搜索中转").fixedSize()
                                Text("搜索")
                            }.foregroundStyle(Ink.muted)
                        } else {
                            Text(verbatim: session.query).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        if session.query.isEmpty {
                            Text("⌘F").font(.system(size: 11)).foregroundStyle(Ink.muted).padding(.trailing, 6)
                        }
                    }.frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel("搜索剪贴板和文件")
            }
            if !session.query.isEmpty {
                GlyphButton(icon: "xmark.circle.fill", title: "清除搜索") { session.query = "" }
            }
        }
        .padding(.leading, 9).padding(.trailing, 3)
        .frame(minWidth: 136, maxWidth: .infinity).frame(height: 30)
        .background(Ink.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? Ink.mint : Ink.rule).allowsHitTesting(false))
    }
}
