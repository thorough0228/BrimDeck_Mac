import SwiftUI

struct AgentPager: View {
    let page: AgentPages
    let change: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            previousNext(-1)
            Text("\(page.index + 1) / \(page.count)").font(.system(size: 11, weight: .medium))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            previousNext(1)
        }.foregroundStyle(Ink.muted)
    }

    private func previousNext(_ step: Int) -> some View {
        Button { change(page.index + step) } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 24)
        }.buttonStyle(DeckButtonStyle())
            .disabled(!(0..<page.count).contains(page.index + step))
            .accessibilityLabel(step < 0 ? "上一页" : "下一页")
    }
}

struct AgentChoices: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var state: DeckState

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button { state.addingAgent = false } label: {
                    Label("返回", systemImage: "chevron.left").padding(.horizontal, 6).frame(height: 28)
                }.buttonStyle(DeckButtonStyle())
                Text("添加智能体").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("选择内置工具，或添加自定义额度").foregroundStyle(Ink.muted)
            }.frame(height: 28)
            HStack(spacing: 12) {
                builtin(.codex, "使用本机已登录的 Codex，每 5 分钟查询额度与 Token。")
                builtin(.claude, "安装本机状态栏后，随终端响应更新额度与上下文。")
            }
            HStack(spacing: 12) {
                choice("手动录入", "自定义名称和剩余百分比，之后可以随时编辑。", "pencil.line", Ink.purple) {
                    AgentEditor.manual(model: model, state: state)
                }
                choice("本地 JSON", "读取 remainingPercent（0–100）。文件超过 15 分钟未更新将过期。", "doc.text", Ink.blue) {
                    AgentEditor.chooseFile(model: model, state: state)
                }
            }
        }
    }

    private func builtin(_ p: AIProvider, _ detail: String) -> some View {
        choice(p.title, detail, p.symbol, p.accent, added: model.sources.enabled(p)) {
            AgentEditor.add(p, model: model, state: state)
        }
    }

    private func choice(_ title: String, _ detail: String, _ icon: String, _ tint: Color,
                        added: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Image(systemName: icon).foregroundStyle(tint).font(.system(size: 14, weight: .semibold))
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    Spacer()
                    if added {
                        Label("已添加", systemImage: "checkmark").foregroundStyle(Ink.muted)
                    } else {
                        Image(systemName: "plus.circle.fill").foregroundStyle(tint).font(.system(size: 17))
                    }
                }
                Text(detail).font(.system(size: 11.5)).lineSpacing(2)
                    .foregroundStyle(Ink.muted).lineLimit(2).multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 15).frame(width: 278, height: 89).card(tint: tint)
        }
        .buttonStyle(DeckButtonStyle(tint: tint)).disabled(added || model.isDemo)
        .accessibilityLabel(title + (added ? " 已添加" : "，" + detail))
    }
}
