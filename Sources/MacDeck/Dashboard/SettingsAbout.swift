import SwiftUI

struct SettingsAbout: View {
    let state: DeckState

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.4.1"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "15"

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 11) {
                    Image(systemName: "rectangle.topthird.inset.filled")
                        .font(.system(size: 24, weight: .semibold)).foregroundStyle(Ink.mint)
                        .frame(width: 44, height: 44)
                        .background(Ink.mint.opacity(0.11), in: RoundedRectangle(cornerRadius: 13))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("MacDeck").font(.system(size: 19, weight: .bold, design: .rounded))
                        Text("版本 \(Self.version) · 构建 \(Self.build)").font(.system(size: 11))
                            .monospacedDigit().foregroundStyle(Ink.muted)
                    }
                }
                Rectangle().fill(Ink.rule).frame(height: 1)
                Text("权限与数据").font(.system(size: 13, weight: .semibold))
                VStack(alignment: .leading, spacing: 7) {
                    note("lock", "日历和系统横幅按需授权。控制外部播放器需允许自动化或辅助功能。")
                    note("internaldrive", "剪贴板历史仅存内存，文件只保留引用。")
                    note("network", "天气提交城市名和城市坐标，无需定位。Codex 查询使用本机登录。")
                }
            }
            .padding(.horizontal, 15).frame(width: 264, height: 236).card(tint: Ink.mint)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("快速上手").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text("菜单栏可改快捷键").foregroundStyle(Ink.muted).font(.system(size: 11.5))
                }
                Text("默认 ⌃⌥D 固定面板，再按下方快捷键切页。")
                    .font(.system(size: 11.5)).foregroundStyle(Ink.muted)
                Grid(horizontalSpacing: 8, verticalSpacing: 5) {
                    ForEach(0..<(DeckPage.allCases.count + 1) / 2, id: \.self) { row in
                        GridRow {
                            destination(DeckPage.allCases[row * 2])
                            if row * 2 + 1 < DeckPage.allCases.count {
                                destination(DeckPage.allCases[row * 2 + 1])
                            }
                        }
                    }
                }
            }.padding(.horizontal, 14).frame(width: 292, height: 236).card(tint: Ink.blue)
        }
    }

    private func note(_ symbol: String, _ title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).frame(width: 13).foregroundStyle(Ink.mint).accessibilityHidden(true)
            Text(title).foregroundStyle(Ink.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 11.5))
    }

    private func destination(_ page: DeckPage) -> some View {
        Button { SettingsRoute.page(page).open(state) } label: {
            HStack(spacing: 7) {
                Image(systemName: page.icon).frame(width: 15).foregroundStyle(Ink.blue)
                Text(page.label).foregroundStyle(.white)
                Spacer(minLength: 3)
                Text("⌘" + String(page.shortcut.character)).monospacedDigit()
            }.font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 10).frame(width: 128, height: 29)
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(DeckButtonStyle(tint: Ink.blue)).accessibilityLabel("打开" + page.label)
    }
}
