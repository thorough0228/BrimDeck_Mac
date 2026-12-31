import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TransferPage: View {
    @ObservedObject var transfer: TransferModel
    @ObservedObject var state: DeckState
    @ObservedObject var session: TransferSession

    var body: some View {
        let clips = session.clips
        let files = session.files
        return VStack(spacing: 10) {
            HStack(spacing: 5) {
                section(.clipboard, "剪贴板", "doc.on.clipboard", clips.count)
                section(.files, "文件中转", "folder", files.count)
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
                if session.showingDetail {
                    TransferButton(title: "返回列表", icon: "chevron.left", tint: Ink.mint) { session.layer = .list }
                } else if case .privacy = session.layer {
                    TransferButton(title: "返回", icon: "chevron.left") { session.layer = .list }
                } else if session.isList && state.transferSection == .clipboard {
                    if !transfer.privacyBlocked {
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
                    TransferButton(title: transfer.privacyBlocked ? "修复隐私规则" : "隐私",
                                   icon: "hand.raised", tint: transfer.privacyBlocked ? Ink.amber : nil) {
                        session.layer = .privacy
                    }
                } else if session.isList {
                    GlyphButton(icon: "arrow.clockwise", title: "重新检查文件引用") {
                        transfer.refreshFiles()
                    }.disabled(transfer.isDemo)
                    TransferButton(title: "选择文件或文件夹", icon: "plus", tint: Ink.mint) {
                        selectFiles()
                    }.disabled(transfer.isDemo)
                }
            }.frame(height: 32)
            Group {
                switch session.layer {
                case .clearClips(let ids, let filtered):
                    clearPrompt("清空" + (filtered ? "当前匹配的" : "全部") + "\(ids.count) 条记录？",
                                "包括范围内的收藏，系统剪贴板保持不变。")
                case .clearFiles(let ids, let scope):
                    clearPrompt("移除\(scope)\(ids.count) 项引用？", "仅移除中转引用，保留原文件和文件夹。")
                case .privacy:
                    TransferPrivacy(transfer: transfer, state: state)
                case .clip(let id):
                    TransferDetail(transfer: transfer, session: session, id: id, file: false)
                case .file(let id):
                    TransferDetail(transfer: transfer, session: session, id: id, file: true)
                case .list, .filters:
                    if state.transferSection == .files {
                        ShelfPane(transfer: transfer, session: session, items: files)
                    } else {
                        ClipboardPane(transfer: transfer, session: session, items: clips)
                    }
                }
            }.frame(width: 568, height: 236)
        }
        .onAppear {
            if transfer.privacyBlocked && state.transferSection == .clipboard { session.layer = .privacy }
            if state.transferSection == .files && state.expanded && !transfer.isDemo { transfer.refreshFiles() }
        }
        .onChange(of: state.transferSection) { _, section in
            if section == .files && state.expanded && !transfer.isDemo { transfer.refreshFiles() }
        }
        .onChange(of: files.map(\.id)) { _, _ in session.pruneSelection() }
    }

    private func section(_ item: TransferSection, _ label: String, _ icon: String, _ count: Int) -> some View {
        let selected = state.transferSection == item
        return Button {
            state.transferSection = item
            session.layer = .list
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

    private func clearPrompt(_ title: String, _ explanation: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "trash").font(.system(size: 22)).foregroundStyle(Ink.red)
            Text(title).font(.system(size: 16, weight: .semibold))
            VStack(spacing: 5) {
                Text(explanation)
                Text("其他记录及确认期间新增或更改的项目都会保留。")
            }.foregroundStyle(Ink.muted)
            HStack(spacing: 12) {
                TransferButton(title: "取消", icon: "xmark") { session.layer = .list }
                TransferButton(title: "确认移除", icon: "trash", tint: Ink.red) { session.confirmRemoval() }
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
