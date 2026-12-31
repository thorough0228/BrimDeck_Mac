import SwiftUI

struct PageTitle: View {
    let page: DeckPage

    var body: some View {
        Label {
            Text(page.label).font(.system(size: 15, weight: .semibold))
        } icon: {
            Image(systemName: page.icon).font(.system(size: 15, weight: .medium)).foregroundStyle(Ink.mint)
        }.padding(.leading, 5)
    }
}

struct WeatherDashboard: View {
    @ObservedObject var weather: WeatherModel
    @ObservedObject var state: DeckState
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                PageTitle(page: .weather)
                Spacer()
                WeatherControls(weather: weather)
            }.frame(height: 32)
            WeatherPage(weather: weather, state: state).frame(width: 568, height: 236)
        }
    }
}

struct NotificationsDashboard: View {
    @ObservedObject var inbox: InboxModel
    @ObservedObject var state: DeckState
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                PageTitle(page: .notifications)
                if inbox.unreadCount > 0 {
                    Text("\(inbox.unreadCount) 未读").foregroundStyle(Ink.amber).monospacedDigit()
                }
                InboxSearch(state: state)
                Spacer()
                BannerControl(inbox: inbox, state: state)
            }.frame(height: 32)
            InboxPage(inbox: inbox, state: state).frame(width: 568, height: 236)
        }
    }
}

struct PageStepper: View {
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
