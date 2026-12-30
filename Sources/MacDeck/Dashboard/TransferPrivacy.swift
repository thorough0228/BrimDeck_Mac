import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TransferPrivacy: View {
    @ObservedObject var transfer: TransferModel
    @ObservedObject var state: DeckState
    @State private var invalidApp = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                Label("自动清理", systemImage: "clock.arrow.circlepath").font(.system(size: 14, weight: .semibold))
                HStack(spacing: 4) {
                    interval(15, "15 分钟")
                    interval(60, "1 小时")
                    interval(1440, "24 小时")
                }
                Text("收藏也会到期。退出应用时清空。\n最多 50 条，共 16 MiB。")
                    .font(.system(size: 11.5)).foregroundStyle(Ink.muted).lineSpacing(3)
                Rectangle().fill(Ink.rule).frame(height: 1)
                Text("演示时暂停记录。退出演示后会恢复未过期的历史，需手动重新开启记录。")
                    .font(.system(size: 11.5)).foregroundStyle(Ink.muted).lineSpacing(3)
            }
            .padding(15).frame(width: 268, height: 236, alignment: .topLeading)
            .card(tint: Ink.mint)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("排除应用").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    TransferButton(title: "添加应用", icon: "plus", tint: Ink.mint) { chooseApp() }
                        .disabled(transfer.isDemo)
                }
                Text(invalidApp ? "未能获取应用标识，请重新选择。" : "根据前台应用判断来源，无法保证过滤所有敏感信息。")
                    .font(.system(size: 11.5)).lineSpacing(2)
                    .foregroundStyle(invalidApp ? Ink.amber : Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if transfer.excludedApps.isEmpty {
                    Text("尚未添加自定义排除项")
                        .foregroundStyle(Ink.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if transfer.excludedApps.count <= 4 {
                    appRows
                } else {
                    ScrollView { appRows.padding(.trailing, 12) }
                }
            }
            .padding(15).frame(width: 288, height: 236, alignment: .topLeading)
            .card(tint: Ink.blue)
        }
    }

    private var appRows: some View {
        VStack(spacing: 2) {
            ForEach(transfer.excludedApps, id: \.self) { id in
                HStack {
                    Text(verbatim: id).lineLimit(1).truncationMode(.middle)
                        .font(.system(size: 11.5, design: .monospaced)).help(id)
                    Spacer()
                    GlyphButton(icon: "xmark", title: "取消排除 " + id) { transfer.includeApp(id) }
                }
            }
        }
    }

    private func interval(_ minutes: Int, _ label: String) -> some View {
        let active = transfer.retentionMinutes == minutes
        return Button { transfer.setRetention(minutes) } label: {
            Text(label).font(.system(size: 11.5, weight: .medium))
                .frame(maxWidth: .infinity).frame(height: 28)
        }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: active))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func chooseApp() {
        guard !transfer.isDemo else { return }
        state.pinned = true
        let panel = NSOpenPanel()
        panel.title = "排除应用"
        panel.prompt = "排除"
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url, state.expanded, !transfer.isDemo else { return }
        guard let identifier = Bundle(url: url)?.bundleIdentifier else {
            invalidApp = true
            return
        }
        invalidApp = false
        transfer.excludeApp(identifier)
    }
}
