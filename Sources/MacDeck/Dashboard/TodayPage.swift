import SwiftUI

struct TodayPage: View {
    let model: DashboardModel
    @ObservedObject var state: DeckState

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                section(.calendar, "日历", "calendar")
                section(.weather, "天气", "cloud.sun")
                InboxTab(inbox: model.inbox, state: state)
                Spacer(minLength: 4)
                switch state.todaySection {
                case .calendar: AgendaControls(agenda: model.agenda, state: state)
                case .weather: WeatherControls(weather: model.weather)
                case .notifications: BannerControl(inbox: model.inbox, state: state)
                }
            }.frame(height: 32)
            Group {
                switch state.todaySection {
                case .calendar: AgendaPage(agenda: model.agenda)
                case .weather: WeatherPage(weather: model.weather, state: state)
                case .notifications: InboxPage(inbox: model.inbox, state: state)
                }
            }.frame(width: 568, height: 236)
        }
    }

    private func section(_ value: TodaySection, _ label: String, _ icon: String) -> some View {
        TodayTabButton(selected: state.todaySection == value, title: label, icon: icon) {
            state.todaySection = value
        }
    }
}

private struct InboxTab: View {
    @ObservedObject var inbox: InboxModel
    @ObservedObject var state: DeckState
    var body: some View {
        TodayTabButton(selected: state.todaySection == .notifications, title: "通知", icon: "bell",
                       count: inbox.unreadCount) { state.todaySection = .notifications }
    }
}

private struct TodayTabButton: View {
    let selected: Bool
    let title: String
    let icon: String
    var count = 0
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
                if count > 0 {
                    Text(count > 99 ? "99+" : String(count))
                        .foregroundStyle(Ink.amber).monospacedDigit().font(.system(size: 11, weight: .bold))
                }
            }
            .lineLimit(1).font(.system(size: 12.5, weight: .semibold))
            .padding(.horizontal, 12).frame(height: 32)
        }
        .buttonStyle(DeckButtonStyle(tint: selected ? Ink.mint : .white, active: selected))
        .accessibilityLabel(count == 0 ? title : "\(title)，\(count) 条未读")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct TodayFooter: View {
    let model: DashboardModel
    let section: TodaySection
    var body: some View {
        switch section {
        case .calendar:
            AgendaStatus(agenda: model.agenda)
            Spacer(minLength: 4)
        case .weather:
            WeatherFooter(weather: model.weather)
        case .notifications:
            InboxStatus(inbox: model.inbox)
            Spacer(minLength: 4)
        }
        if !model.isDemo && section != .weather {
            TransferButton(title: "体验演示", icon: "play.circle", tint: Ink.mint) { model.isDemo = true }
                .help("演示使用模拟数据，并暂停剪贴板记录")
        }
    }
}

struct TodayPager: View {
    @Binding var page: Int
    let last: Int

    var body: some View {
        if last > 0 {
            HStack(spacing: 1) {
                GlyphButton(icon: "chevron.left", title: "上一页") { page = max(0, min(page, last) - 1) }
                    .disabled(page == 0)
                Text("\(min(page, last) + 1)/\(last + 1)").font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(Ink.muted).accessibilityLabel("第 \(min(page, last) + 1) 页，共 \(last + 1) 页")
                GlyphButton(icon: "chevron.right", title: "下一页") { page = min(last, page + 1) }
                    .disabled(page >= last)
            }.fixedSize()
        }
    }
}
