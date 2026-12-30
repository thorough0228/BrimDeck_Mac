import AppKit
import SwiftUI

struct WeatherControls: View {
    @ObservedObject var weather: WeatherModel
    var body: some View {
        if weather.isLoading {
            Label("读取中…", systemImage: "hourglass").foregroundStyle(Ink.muted)
        }
        if weather.city != nil {
            TransferButton(title: "刷新", icon: "arrow.clockwise") { weather.refresh() }
                .disabled(weather.isLoading)
        }
        if weather.city != nil || !weather.cities.isEmpty || weather.isLoading {
            TransferButton(title: "清除", icon: "xmark.circle") { weather.clear() }
                .help("取消请求并清除已选城市、结果和天气数据")
        }
    }
}

struct WeatherFooter: View {
    @ObservedObject var weather: WeatherModel
    var body: some View {
        HStack(spacing: 7) {
            if weather.isStale {
                Label("已过期", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Ink.amber).fixedSize()
            }
            if let date = weather.updatedAt {
                Text("更新于 " + DeckClock.stamp(date, now: Date())).monospacedDigit().fixedSize()
            } else if weather.isDemo {
                Text("模拟天气 · 不联网")
            } else {
                Label("无需定位", systemImage: "location.slash")
            }
            Spacer(minLength: 1)
            credit("天气", "Open-Meteo", "https://open-meteo.com/")
            credit("地名", "GeoNames", "https://www.geonames.org/")
        }
    }

    private func credit(_ label: String, _ name: String, _ address: String) -> some View {
        Button {
            guard !weather.isDemo, let url = URL(string: address) else { return }
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 4) {
                Text(label)
                Text(name).underline().foregroundStyle(Ink.blue)
                if !weather.isDemo { Image(systemName: "arrow.up.right").font(.system(size: 9)) }
            }.padding(.horizontal, 3).frame(height: 26)
        }.buttonStyle(DeckButtonStyle()).disabled(weather.isDemo)
            .help(weather.isDemo ? "演示期间不打开网站" : "打开 " + name)
    }
}

struct WeatherPage: View {
    @ObservedObject var weather: WeatherModel
    @ObservedObject var state: DeckState
    @State private var changing = false

    var body: some View {
        if changing || weather.city == nil {
            CitySearch(weather: weather, state: state, changing: $changing)
        } else if let city = weather.city {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Text(verbatim: city.name).font(.system(size: 16, weight: .semibold))
                            .lineLimit(1).help(city.name)
                        Spacer(minLength: 1)
                        TransferButton(title: "切换", icon: "arrow.left.arrow.right") { changing = true }
                    }
                    Text(verbatim: city.detail).font(.system(size: 11)).lineLimit(1)
                        .foregroundStyle(Ink.muted).help(city.detail)
                    Spacer(minLength: 1)
                    HStack(spacing: 9) {
                        if let report = weather.report {
                            Image(systemName: report.symbol).font(.system(size: 28)).foregroundStyle(Ink.amber)
                                .accessibilityHidden(true)
                        }
                        Text(WeatherDisplay.temperature(weather.report?.temperature))
                            .font(.system(size: 32, weight: .semibold, design: .rounded)).monospacedDigit()
                            .minimumScaleFactor(0.7)
                    }
                    Text(weather.report?.summary ?? "暂无实况").font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 3)
                    measurement("体感", WeatherDisplay.temperature(weather.report?.apparent))
                    measurement("湿度", WeatherDisplay.percent(weather.report?.humidity))
                    measurement("风速", WeatherDisplay.speed(weather.report?.wind))
                }
                .lineLimit(1).padding(14).frame(width: 206, height: 236).card(tint: Ink.blue)
                ForecastCard(days: weather.report?.days ?? [], status: weather.status,
                             loading: weather.isLoading, stale: weather.isStale)
            }
        }
    }

    private func measurement(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(Ink.muted)
            Spacer()
            Text(value).monospacedDigit()
        }
    }
}

enum WeatherDisplay {
    static func temperature(_ n: Double?) -> String {
        guard let n, n.isFinite else { return "—" }
        return String(format: "%.0f℃", abs(n) < 0.5 ? 0 : n)
    }
    static func speed(_ n: Double?) -> String {
        guard let n, n.isFinite, n >= 0 else { return "—" }
        return String(format: "%.1f km/h", n)
    }
    static func percent(_ n: Int?) -> String {
        guard let n, (0...100).contains(n) else { return "—" }
        return "\(n)%"
    }
}

struct ForecastCard: View {
    let days: [WeatherDay]
    let status: String
    let loading: Bool
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("五天预报").font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Text("当地日期  ·  降水概率  ·  低 / 高")
                    .font(.system(size: 11)).foregroundStyle(Ink.muted)
            }.frame(height: 26)
            if days.isEmpty {
                Text(loading ? "正在读取天气…" : status.isEmpty ? "暂无预报" : status)
                    .multilineTextAlignment(.center).foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(days.prefix(5)) { day in
                    HStack(spacing: 6) {
                        Text(day.label).frame(width: 62, alignment: .leading)
                        Image(systemName: day.symbol).foregroundStyle(Ink.blue).frame(width: 22)
                        Text(day.summary).frame(maxWidth: .infinity, alignment: .leading)
                        Text(WeatherDisplay.percent(day.rain)).foregroundStyle(Ink.blue).frame(width: 42, alignment: .trailing)
                            .accessibilityLabel("降水概率 " + WeatherDisplay.percent(day.rain))
                        Text(WeatherDisplay.temperature(day.low)).foregroundStyle(Ink.muted).frame(width: 43, alignment: .trailing)
                        Text(WeatherDisplay.temperature(day.high)).frame(width: 43, alignment: .trailing)
                    }
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    .frame(height: 33).overlay(alignment: .top) { Rectangle().fill(Ink.rule).frame(height: 0.75) }
                    .accessibilityElement(children: .combine).help(day.label + " · " + day.summary)
                }
                Spacer(minLength: 0)
                Text(status.isEmpty ? stale ? "数据已过期，请刷新预报" : "含今天在内的当地预报" : status)
                    .font(.system(size: 11.5)).foregroundStyle(stale ? Ink.amber : Ink.muted)
                    .lineLimit(1).minimumScaleFactor(0.85).help(status)
            }
        }.padding(.horizontal, 14).padding(.vertical, 12).frame(width: 350, height: 236).card()
    }
}

private struct CitySearch: View {
    @ObservedObject var weather: WeatherModel
    @ObservedObject var state: DeckState
    @Binding var changing: Bool
    @State private var query = ""
    @State private var editing = false
    @State private var pinnedForSearch = false
    @State private var page = 0
    @FocusState private var focused: Bool

    private var input: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let last = max(0, weather.cities.count - 1) / 3
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                field
                TransferButton(title: "搜索", icon: "magnifyingglass", tint: Ink.mint) { search() }
                    .disabled(input.isEmpty || weather.isLoading)
                if weather.city != nil {
                    TransferButton(title: "返回", icon: "chevron.left") {
                        weather.cancelSearch()
                        changing = false
                    }
                }
            }
            Text(weather.isDemo ? "演示只使用模拟城市，不发送搜索内容。" :
                 "搜索会向 Open-Meteo 提交城市名，选中后提交该城市坐标获取预报。无需定位。")
                .font(.system(size: 11.5)).foregroundStyle(Ink.muted)
            if weather.cities.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: weather.isLoading ? "hourglass" : "cloud.sun")
                        .font(.system(size: 30)).foregroundStyle(Ink.blue)
                    Text(weather.status.isEmpty ? "输入城市名查看当地天气" : weather.status)
                        .font(.system(size: 14, weight: .medium)).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text(weather.status.isEmpty ? "请选择城市" : weather.status).lineLimit(1).help(weather.status)
                    Spacer()
                    PageStepper(page: $page, last: last)
                }.frame(height: 25)
                ForEach(weather.cities.dropFirst(min(last, page) * 3).prefix(3)) { city in
                    Button {
                        finishEditing()
                        weather.select(city)
                        changing = false
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "mappin.and.ellipse").foregroundStyle(Ink.mint)
                            Text(verbatim: city.name).fontWeight(.semibold).foregroundStyle(.white)
                            Text(verbatim: city.detail)
                            Spacer(minLength: 1)
                            Image(systemName: "chevron.right")
                        }.lineLimit(1).padding(.horizontal, 8).frame(height: 32)
                    }
                    .buttonStyle(DeckButtonStyle(tint: Ink.mint))
                    .help(city.name + " · " + city.detail).disabled(weather.isLoading)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14).frame(width: 568, height: 236).card(tint: Ink.blue)
        .onChange(of: state.pinned) { _, value in
            if !value { pinnedForSearch = false; finishEditing() }
        }
        .onChange(of: state.expanded) { _, value in if !value { finishEditing() } }
        .onChange(of: weather.cities.map(\.id)) { _, _ in page = 0 }
        .onDisappear { finishEditing() }
    }

    private var field: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
            if editing {
                TextField("输入城市名", text: $query)
                    .textFieldStyle(.plain).autocorrectionDisabled().focused($focused)
                    .task {
                        await Task.yield()
                        if !Task.isCancelled && state.pinned { focused = true }
                    }
                    .onSubmit { search() }
            } else {
                Button {
                    if !state.pinned { state.pinned = true; pinnedForSearch = true }
                    editing = true
                } label: {
                    Text(query.isEmpty ? "输入城市名" : query).lineLimit(1)
                        .foregroundStyle(query.isEmpty ? Ink.muted : .white)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).keyboardShortcut("f", modifiers: .command)
                    .accessibilityLabel("输入城市名")
            }
            if !query.isEmpty { GlyphButton(icon: "xmark.circle.fill", title: "清除输入") { query = "" } }
        }.padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 32)
            .background(Ink.backdrop.opacity(0.6), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? Ink.mint : Ink.rule).allowsHitTesting(false))
    }

    private func search() {
        guard !input.isEmpty, !weather.isLoading else { return }
        page = 0
        weather.search(input)
    }

    private func finishEditing() {
        focused = false
        editing = false
        if pinnedForSearch { pinnedForSearch = false; state.pinned = false }
    }
}
