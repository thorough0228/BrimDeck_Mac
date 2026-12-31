import SwiftUI
import ImageIO

struct ClipboardPane: View {
    @ObservedObject var transfer: TransferModel
    @ObservedObject var session: TransferSession
    let items: [ClipRecord]

    var body: some View {
        TransferRows(session: session, items: items, file: false) {
            TransferButton(title: "仅收藏", icon: session.favoritesOnly ? "star.fill" : "star",
                           tint: session.favoritesOnly ? Ink.amber : nil) { session.favoritesOnly.toggle() }
                .fixedSize().accessibilityAddTraits(session.favoritesOnly ? .isSelected : [])
            TransferButton(title: session.clipsFiltered ? "清空匹配" : "清空", icon: "trash") {
                session.requestRemoval()
            }.fixedSize().disabled(items.isEmpty).help("清空当前所有匹配页，包括其中的收藏")
        } row: { item in
            ClipRow(transfer: transfer, session: session, item: item)
        } empty: { empty }
    }

    private var empty: some View {
        let filtered = session.clipsFiltered
        return VStack(spacing: 10) {
            Image(systemName: filtered ? "magnifyingglass" : "doc.on.clipboard")
                .font(.system(size: 25, weight: .medium)).foregroundStyle(Ink.mint)
            Text(filtered ? "没有匹配的记录" : transfer.isDemo ? "演示记录已清空" : transfer.monitoring ? "等待新的复制内容" : "剪贴板历史已关闭")
                .font(.system(size: 16, weight: .semibold))
            if filtered {
                TransferButton(title: "重置筛选", icon: "arrow.counterclockwise", tint: Ink.mint) {
                    session.query = ""
                    session.favoritesOnly = false
                    session.kind = nil
                    session.layer = .list
                }
            } else if !transfer.isDemo {
                Text(transfer.monitoring ? "复制文字或图片后，新记录会出现在这里。" : "点“收录当前”保存一项文字或图片，或开启历史，自动记录之后复制的内容。")
                    .foregroundStyle(Ink.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).card(tint: Ink.mint)
    }
}

private struct ClipRow: View {
    let transfer: TransferModel
    let session: TransferSession
    let item: ClipRecord

    var body: some View {
        let id = item.id
        let demo = transfer.isDemo
        return HStack(spacing: 5) {
            Button { [weak transfer, weak session] in
                if demo { session?.detail(id, file: false) }
                else { transfer?.copyClip(id) }
            } label: {
                HStack(spacing: 9) {
                    ClipPreview(item: item)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.preview)
                            .font(.system(size: 12.5, weight: .medium, design: item.kind == .code ? .monospaced : .default))
                            .foregroundStyle(item.kind == .link ? Ink.blue : .white).lineLimit(1)
                        Text(item.kind.label).font(.system(size: 10.5)).foregroundStyle(Ink.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(DeckClock.stamp(item.createdAt, now: Date())).monospacedDigit()
                        .font(.system(size: 11)).foregroundStyle(Ink.muted).fixedSize()
                }.padding(.horizontal, 7).frame(height: 37)
            }
            .buttonStyle(DeckButtonStyle(tint: Ink.mint))
            .accessibilityLabel((demo ? "查看详情，" : "复制，") + item.kind.label + "，" + item.preview)
            .help(demo ? "查看详情 · 演示时不写入剪贴板" : "点按复制")
            GlyphButton(icon: "info.circle", title: "查看记录详情") { [weak session] in session?.detail(id, file: false) }
            Button { [weak transfer] in transfer?.toggleFavorite(id) } label: {
                Image(systemName: item.favorite ? "star.fill" : "star").frame(width: 28, height: 28)
            }
            .buttonStyle(DeckButtonStyle(tint: Ink.amber, active: item.favorite))
            .accessibilityLabel(item.favorite ? "取消收藏" : "收藏")
            .help(item.favorite ? "取消收藏" : "收藏")
            GlyphButton(icon: demo ? "lock" : "doc.on.doc", title: demo ? "演示中无法复制" : "复制此条记录") {
                [weak transfer] in transfer?.copyClip(id)
            }.disabled(demo)
            GlyphButton(icon: "xmark", title: "移除此条记录") { [weak transfer] in transfer?.removeClip(id) }
        }
        .padding(.horizontal, 7).frame(height: 45).card()
    }
}

struct ClipPreview: View {
    let item: ClipRecord

    var body: some View {
        Group {
            if case .png(let data) = item.payload, let image = Self.thumbnail(data, maxPixels: 96) {
                Image(decorative: image, scale: 2).resizable().scaledToFill()
            } else if item.kind == .color, case .text(let value) = item.payload, let color = Self.swatch(value) {
                RoundedRectangle(cornerRadius: 5).fill(color)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Ink.muted.opacity(0.45)))
            } else {
                Image(systemName: item.kind.icon)
                    .foregroundStyle(item.kind == .link ? Ink.blue : item.kind == .code ? Ink.apricot : Ink.mint)
            }
        }
        .frame(width: 35, height: 28)
        .background(Ink.mint.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    }

    static func swatch(_ value: String) -> Color? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.first == "#" else { return nil }
        var digits = String(text.dropFirst())
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        if digits.count == 6 { digits += "ff" }
        guard digits.count == 8, let rgba = UInt32(digits, radix: 16) else { return nil }
        func channel(_ shift: Int) -> Double { Double((rgba >> shift) & 255) / 255 }
        return Color(.sRGB, red: channel(24), green: channel(16), blue: channel(8), opacity: channel(0))
    }

    static func thumbnail(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ] as CFDictionary)
    }
}
