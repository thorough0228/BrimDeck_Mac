import SwiftUI

struct SessionPage: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var state: DeckState
    @State private var filter = SessionFilter.all

    var body: some View {
        if model.sessions.isEmpty {
            empty
        } else {
            let matches = model.sessions.filter(filter.includes)
            VStack(spacing: 10) {
                filters
                if matches.isEmpty {
                    VStack(spacing: 10) {
                        Text("暂无“\(filter.rawValue)”会话").foregroundStyle(Ink.muted)
                        Button { filter = .all } label: {
                            Text("查看全部").padding(.horizontal, 12).frame(height: 28)
                        }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).card()
                } else if matches.count > 4 {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(matches) { sessionRow($0) }
                        }
                        .padding(.trailing, 12)
                    }
                    .id(filter)
                } else {
                    VStack(spacing: 6) {
                        ForEach(matches) { sessionRow($0) }
                    }.frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }

    private var filters: some View {
        HStack(spacing: 6) {
            ForEach(SessionFilter.allCases, id: \.self) { item in
                let selected = item == filter
                let count = model.sessions.filter(item.includes).count
                Button { filter = item } label: {
                    HStack(spacing: 5) {
                        Text(item.rawValue)
                        Text("\(count)").monospacedDigit()
                            .foregroundStyle(item == .waiting && count > 0 ? Ink.amber : selected ? Ink.mint : Ink.muted)
                    }
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .padding(.horizontal, 11).frame(height: 32)
                }
                .buttonStyle(DeckButtonStyle(tint: selected ? Ink.mint : .white, active: selected))
                .accessibilityLabel("\(item.rawValue)，\(count) 个会话")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer()
            Text("按状态与更新时间排序").font(.system(size: 11)).foregroundStyle(Ink.muted)
                .padding(.trailing, 6)
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "terminal").font(.system(size: 26)).foregroundStyle(Ink.mint)
            Text(model.sources.sessions ? "等待工具上报" : "在这里跟踪编程会话")
                .font(.system(size: 16, weight: .semibold))
            Text(model.sources.sessions ? "安装并信任 Hooks 后，开启一次新会话即可查看状态。" : "开启会话接收，为工具安装 Hooks，即可查看审批提醒和任务进度。")
                .foregroundStyle(Ink.muted)
            Button { SettingsRoute.sources.open(state) } label: {
                Label("会话接入设置", systemImage: "gearshape")
                    .padding(.horizontal, 12).frame(height: 31)
            }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
        }.frame(maxWidth: .infinity, maxHeight: .infinity).card()
    }

    private func sessionRow(_ item: AISession) -> some View {
        let color: Color = switch item.state {
        case .waiting: Ink.amber
        case .running: Ink.mint
        case .failed: Ink.red
        default: Ink.muted
        }
        let symbol: String = switch item.state {
        case .waiting: "bell.fill"
        case .running: "waveform"
        case .finished: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        case .unknown: "questionmark.circle"
        }
        return HStack(spacing: 10) {
            ProviderGlyph(provider: item.provider, size: 28)
            Text(item.provider.title).font(.system(size: 13, weight: .semibold))
                .frame(width: 96, alignment: .leading)
            Text("#" + item.id.suffix(8)).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.muted)
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                Image(systemName: symbol).frame(width: 14).accessibilityHidden(true)
                Text(item.state.title)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(color).frame(width: 82, alignment: .leading)
            Text(DeckClock.time(item.updatedAt, seconds: true))
                .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.muted)
                .help(item.updatedAt.formatted(date: .abbreviated, time: .standard))
            Spacer(minLength: 4)
            Button { model.openTool(item.provider) } label: {
                HStack(spacing: 4) {
                    Text("打开来源")
                    Image(systemName: "arrow.up.right")
                }
                .font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 9).frame(height: 28)
            }
            .buttonStyle(DeckButtonStyle(tint: item.state == .waiting ? Ink.amber : .white, active: true))
            .disabled(model.isDemo)
            .accessibilityLabel("打开 \(item.provider.title) 来源应用或终端")
            .help(model.isDemo ? "演示模式不打开外部应用" : "打开来源应用或终端，手动选择对应会话")
        }
        .lineLimit(1)
        .padding(.horizontal, 15)
        .frame(height: 54)
        .card(tint: item.state == .waiting ? Ink.amber : .clear)
    }
}
