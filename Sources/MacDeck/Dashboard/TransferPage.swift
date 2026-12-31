import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TransferPage: View {
    @ObservedObject var transfer: TransferModel
    @ObservedObject var state: DeckState
    @State private var privacy = false
    @State private var clearing = false

    init(transfer: TransferModel, state: DeckState) {
        self.transfer = transfer
        self.state = state
        _privacy = State(initialValue: transfer.privacyBlocked)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 5) {
                section(.clipboard, "剪贴板", "doc.on.clipboard", transfer.clips.count)
                section(.files, "文件中转", "folder", transfer.files.count)
                Spacer(minLength: 2)
                if state.transferSection == .files && transfer.monitoring {
                    Button { transfer.setMonitoring(false) } label: {
                        Label("剪贴板记录中", systemImage: "pause.circle.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 7).frame(height: 28)
                    }
                    .buttonStyle(DeckButtonStyle(tint: Ink.amber, active: true))
                    .accessibilityLabel("剪贴板记录中，点击暂停")
                    .help("暂停剪贴板记录")
                }
                if !clearing && state.transferSection == .clipboard {
                    if !privacy && !transfer.privacyBlocked {
                        TransferButton(title: "收录当前", icon: "plus", tint: Ink.mint) {
                            state.pinned = true
                            transfer.captureNow()
                        }
                        .disabled(transfer.isDemo)
                        .help(transfer.isDemo ? "演示期间不读取剪贴板" : "仅收录当前的一项文字或图片")
                        TransferButton(title: transfer.monitoring ? "暂停记录" : "开启历史",
                                       icon: transfer.monitoring ? "pause.circle" : "clock.arrow.circlepath",
                                       tint: transfer.monitoring ? Ink.amber : nil) {
                            if !transfer.monitoring { state.pinned = true }
                            transfer.setMonitoring(!transfer.monitoring)
                        }
                        .disabled(transfer.isDemo)
                        .help("仅本次运行期间记录新的复制内容")
                    }
                    TransferButton(title: privacy ? "返回" : (transfer.privacyBlocked ? "修复隐私规则" : "隐私"),
                                   icon: privacy ? "chevron.left" : "hand.raised", tint: transfer.privacyBlocked ? Ink.amber : nil) {
                        privacy.toggle()
                    }
                } else if !clearing {
                    GlyphButton(icon: "arrow.clockwise", title: "重新检查文件引用") {
                        transfer.refreshFiles()
                    }.disabled(transfer.isDemo)
                    TransferButton(title: "选择文件或文件夹", icon: "plus", tint: Ink.mint) {
                        selectFiles()
                    }.disabled(transfer.isDemo)
                }
            }.frame(height: 32)
            Group {
                if clearing {
                    clearPrompt
                } else if state.transferSection == .files {
                    ShelfPane(transfer: transfer) { clearing = true }
                } else if privacy {
                    TransferPrivacy(transfer: transfer, state: state)
                } else {
                    ClipboardPane(transfer: transfer, state: state) { clearing = true }
                }
            }.frame(width: 568, height: 236)
        }
        .onChange(of: state.transferSection) { _, _ in
            privacy = false
            clearing = false
        }
        .onChange(of: state.expanded) { _, open in
            if !open { clearing = false }
        }
    }

    private func section(_ item: TransferSection, _ label: String, _ icon: String, _ count: Int) -> some View {
        let selected = state.transferSection == item
        return Button {
            state.transferSection = item
            clearing = false
            privacy = false
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(label)
                Text("\(count)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .padding(.horizontal, 9).frame(height: 32)
        }
        .buttonStyle(DeckButtonStyle(tint: selected ? Ink.mint : .white, active: selected))
        .accessibilityLabel("\(label)，\(count) 项")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var clearPrompt: some View {
        let clipboard = state.transferSection == .clipboard
        return VStack(spacing: 13) {
            Image(systemName: "trash").font(.system(size: 22)).foregroundStyle(Ink.red)
            Text(clipboard ? "清空剪贴板历史？" : "清空文件中转？")
                .font(.system(size: 16, weight: .semibold))
            Text(clipboard ? "将移除全部记录和收藏，系统剪贴板保持不变。" : "仅移除全部文件引用，原文件和文件夹会保留。")
                .foregroundStyle(Ink.muted)
            HStack(spacing: 12) {
                TransferButton(title: "取消", icon: "xmark") { clearing = false }
                TransferButton(title: "确认清空", icon: "trash", tint: Ink.red) {
                    if clipboard { transfer.clearClips() } else { transfer.clearFiles() }
                    clearing = false
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).card()
    }

    private func selectFiles() {
        guard !transfer.isDemo else { return }
        state.pinned = true
        let picker = NSOpenPanel()
        picker.title = "添加文件或文件夹的引用"
        picker.prompt = "添加"
        picker.canChooseFiles = true
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        NSApp.activate()
        guard picker.runModal() == .OK, state.expanded, !transfer.isDemo else { return }
        transfer.addFiles(picker.urls)
    }
}

struct TransferButton: View {
    let title: String
    let icon: String
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 8).frame(height: 28)
        }
        .buttonStyle(DeckButtonStyle(tint: tint ?? .white, active: tint != nil))
        .accessibilityLabel(title)
    }
}

struct TransferFooter: View {
    @ObservedObject var state: DeckState
    @ObservedObject var transfer: TransferModel
    let demo: () -> Void

    private var hint: String {
        if transfer.isDemo { return "演示时暂停记录和拷贝，退出后需手动重启记录" }
        if state.transferSection == .files { return "仅保存引用，移除不会删除原件" }
        if transfer.privacyBlocked { return "隐私规则损坏 · 收录已停用，请先修复" }
        if transfer.monitoring { return "正在记录新复制的内容 · 仅本次运行" }
        return "自动记录已关闭 · 历史仅存内存"
    }

    var body: some View {
        HStack(spacing: 8) {
            if transfer.status.isEmpty {
                Label(hint, systemImage: transfer.monitoring ? "record.circle" : "lock")
                    .foregroundStyle(transfer.monitoring ? Ink.mint : Ink.muted)
            } else {
                Label(transfer.status, systemImage: "info.circle")
                    .foregroundStyle(.white).help(transfer.status)
            }
            Spacer(minLength: 1)
            if !transfer.isDemo {
                TransferButton(title: "体验演示", icon: "play.circle", tint: Ink.mint, action: demo)
                    .help("演示期间暂停剪贴板记录，退出后需手动重新开启")
            }
        }
    }
}

struct TransferRows<Item: Identifiable, Toolbar: View, Row: View>: View {
    let items: [Item]
    var filter = ""
    @ViewBuilder let toolbar: () -> Toolbar
    @ViewBuilder let row: (Item) -> Row
    @State private var requestedPage = 0

    private var last: Int { max(0, items.count - 1) / 4 }
    private var page: Int { min(last, requestedPage) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                toolbar()
                if last > 0 {
                    Rectangle().fill(Ink.rule).frame(width: 1, height: 16)
                    GlyphButton(icon: "chevron.left", title: "上一页") {
                        requestedPage = max(0, page - 1)
                    }.disabled(page == 0)
                    Text("\(page + 1) / \(last + 1)").monospacedDigit()
                        .font(.system(size: 11)).foregroundStyle(Ink.muted)
                        .accessibilityLabel("第 \(page + 1) 页，共 \(last + 1) 页")
                    GlyphButton(icon: "chevron.right", title: "下一页") {
                        requestedPage = min(last, page + 1)
                    }.disabled(page == last)
                }
            }.frame(height: 30)
            VStack(spacing: 6) {
                ForEach(items.dropFirst(page * 4).prefix(4)) { item in
                    row(item).frame(height: 45)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .onChange(of: last) { _, _ in requestedPage = page }
        .onChange(of: filter) { _, _ in requestedPage = 0 }
    }
}
