import AppKit
import SwiftUI
import ImageIO

struct TransferDetail: View {
    @ObservedObject var transfer: TransferModel
    @ObservedObject var session: TransferSession
    let id: UUID
    let file: Bool

    var body: some View {
        Group {
            if file, let entry = transfer.files.first(where: { $0.id == id }) {
                fileContent(entry)
            } else if !file, let item = transfer.matches("", favoritesOnly: false).first(where: { $0.id == id }) {
                clipContent(item)
            } else {
                Label(file ? "引用已移除" : "记录已过期或移除", systemImage: "clock.badge.exclamationmark")
                    .foregroundStyle(Ink.muted)
            }
        }
        .id(id)
        .frame(width: 536, height: 210)
        .padding(.horizontal, 16).padding(.vertical, 13)
        .card(tint: file ? Ink.blue : Ink.mint)
    }

    private func clipContent(_ item: ClipRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label(item.kind.label, systemImage: item.kind.icon)
                    .foregroundStyle(Ink.mint).font(.system(size: 14, weight: .semibold))
                Text(DeckClock.stamp(item.createdAt, now: Date()))
                    .monospacedDigit().foregroundStyle(Ink.muted)
                Spacer(minLength: 1)
                TransferButton(title: item.favorite ? "已收藏" : "收藏", icon: item.favorite ? "star.fill" : "star",
                               tint: item.favorite ? Ink.amber : nil) { transfer.toggleFavorite(id) }
                TransferButton(title: "复制", icon: "doc.on.doc", tint: Ink.mint) { transfer.copyClip(id) }
                    .disabled(transfer.isDemo)
            }
            Rectangle().fill(Ink.rule).frame(height: 1)
            switch item.payload {
            case .png(let data):
                picture(data)
            case .text(let text):
                if item.kind == .color, let color = ClipPreview.swatch(text) {
                    RoundedRectangle(cornerRadius: 10).fill(color).frame(height: 74)
                }
                FullText(value: text, mono: item.kind == .code || item.kind == .color)
            }
        }
    }

    @ViewBuilder private func picture(_ data: Data) -> some View {
        if let image = ClipPreview.thumbnail(data, maxPixels: 1056),
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int {
            HStack(spacing: 20) {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .frame(width: 318, height: 158)
                VStack(alignment: .leading, spacing: 7) {
                    Text("图片尺寸").font(.system(size: 11)).foregroundStyle(Ink.muted)
                    Text("\(width) × \(height) 像素").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    Text("PNG · " + ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))
                        .foregroundStyle(Ink.muted)
                }.lineLimit(1).minimumScaleFactor(0.8)
            }
        } else {
            Label("无法显示此图片", systemImage: "photo").foregroundStyle(Ink.muted)
        }
    }

    private func fileContent(_ entry: ShelfEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Label(entry.isDirectory ? "文件夹" : "文件", systemImage: entry.isDirectory ? "folder.fill" : "doc.fill")
                    .foregroundStyle(Ink.blue).font(.system(size: 14, weight: .semibold))
                Text(entry.available ? "引用有效" : "引用已失效，请重新添加")
                    .foregroundStyle(entry.available ? Ink.mint : Ink.amber)
                Spacer(minLength: 1)
                GlyphButton(icon: "arrow.clockwise", title: "重新检查文件引用") {
                    transfer.refreshFiles()
                }.disabled(transfer.isDemo)
                TransferButton(title: "Finder 定位", icon: "magnifyingglass") { transfer.revealFile(id) }
                    .disabled(transfer.isDemo || !entry.available)
                TransferButton(title: "拷贝引用", icon: "doc.on.doc", tint: Ink.blue) { transfer.copyFiles([id]) }
                    .disabled(transfer.isDemo || !entry.available)
            }
            Rectangle().fill(Ink.rule).frame(height: 1)
            FullText(value: entry.url.path, mono: true, name: entry.url.lastPathComponent)
        }
    }
}

/// Plain, read-only rendering. No data detectors, links, editor undo stack or
/// context-menu actions that could export simulated content.
private struct FullText: View {
    let value: String
    let mono: Bool
    var name: String? = nil

    var body: some View {
        Group {
            if name == nil && value.utf8.count > 1024 {
                LongClipText(value: value, mono: mono)
            } else {
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView(.vertical) { content.padding(.trailing, 12) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let name {
                Text(verbatim: name).font(.system(size: 15, weight: .semibold))
                Text("完整路径").font(.system(size: 11)).foregroundStyle(Ink.muted)
            }
            Text(verbatim: value)
                .font(.system(size: 13, design: mono ? .monospaced : .default))
                .lineSpacing(4)
        }
        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Avoid measuring a full 256 KiB string as one SwiftUI Text. TextKit can
/// lay out the visible range without sizing every line on each update.
private struct LongClipText: NSViewRepresentable {
    let value: String
    let mono: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        guard let text = scroll.documentView as? NSTextView else { return scroll }
        text.drawsBackground = false
        text.isEditable = false
        text.isSelectable = false
        text.isRichText = false
        text.allowsUndo = false
        text.isAutomaticLinkDetectionEnabled = false
        text.isAutomaticDataDetectionEnabled = false
        text.layoutManager?.allowsNonContiguousLayout = true
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.font = mono ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 13)
        text.textColor = .white
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView, text.string != value else { return }
        text.string = value
        text.scrollToBeginningOfDocument(nil)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
        (scroll.documentView as? NSTextView)?.string = ""
    }
}
