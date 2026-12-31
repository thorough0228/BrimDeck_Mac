import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TransferPrivacy: View {
    @ObservedObject var transfer: TransferModel
    @ObservedObject var state: DeckState
    @State private var invalidApp = false

    var body: some View {
        if transfer.privacyBlocked {
            VStack(spacing: 12) {
                Image(systemName: "hand.raised.fill").font(.system(size: 23)).foregroundStyle(Ink.amber)
                Text("隐私规则损坏，收录已停用").font(.system(size: 15, weight: .semibold))
                Text("请重置规则并重新添加需排除的应用。").foregroundStyle(Ink.muted)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                TransferButton(title: "重置隐私规则", icon: "arrow.counterclockwise", tint: Ink.amber) {
                    confirmReset()
                }
            }
            .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity).card(tint: Ink.amber)
        } else {
            preferences
        }
    }

    private func confirmReset() {
        guard transfer.privacyBlocked, !transfer.isDemo else { return }
        let alert = NSAlert()
        alert.messageText = "重置剪贴板隐私规则？"
        alert.informativeText = "已保存的规则损坏，收录已停用。重置后需重新添加排除应用，保留时长恢复为 1 小时，自动记录保持关闭。"
        alert.addButton(withTitle: "重置").hasDestructiveAction = true
        alert.addButton(withTitle: "取消")
        state.present(alert) { response in
            guard response == .alertFirstButtonReturn, !transfer.isDemo, transfer.privacyBlocked else { return }
            transfer.resetPrivacyPreferences()
        }
    }

    private var preferences: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Label("自动清理", systemImage: "clock.arrow.circlepath").font(.system(size: 14, weight: .semibold))
                HStack(spacing: 4) {
                    interval(15, "15 分钟")
                    interval(60, "1 小时")
                    interval(1440, "24 小时")
                }
                Text("最多 50 条，共 16 MiB。收藏也会到期。\n历史仅存内存，退出时清空。")
                    .font(.system(size: 11.5)).foregroundStyle(Ink.muted).lineSpacing(3)
                Rectangle().fill(Ink.rule).frame(height: 1)
                Text("仅在本机保存保留时长和排除应用。\n重启应用或退出演示后，需手动开启记录。")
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
