import Foundation
import Combine

struct WeatherCity: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    let detail: String
    let latitude: Double
    let longitude: Double
    let timezone: String
}

struct WeatherDay: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let symbol: String
    let summary: String
    let high: Double?
    let low: Double?
    let rain: Int?
}

struct WeatherReport: Equatable, Sendable {
    let temperature: Double?
    let apparent: Double?
    let humidity: Int?
    let wind: Double?
    let summary: String
    let symbol: String
    let days: [WeatherDay]
}

@MainActor
final class WeatherModel: ObservableObject {
    @Published private(set) var isDemo = false
    @Published private(set) var status = "搜索并选择城市"
    @Published private(set) var isLoading = false
    @Published private(set) var cities: [WeatherCity] = []
    @Published private(set) var city: WeatherCity?
    @Published private(set) var report: WeatherReport?
    @Published private(set) var updatedAt: Date?
    @Published private(set) var isStale = false

    private let api: OpenMeteo
    private let now: @Sendable () -> Date
    private var visible = false
    private var request: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var attempts: [Date] = []
    private var lastRefresh: Date?
    private var beforeSearch: String?

    init(api: OpenMeteo = OpenMeteo(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        self.now = now
    }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        if !visible {
            if city != nil { cancelSearch() }
            if isLoading { status = "请求已取消，可重试" }
            cancelRequest()
        }
        checkCache()
    }

    func setDemo(_ demo: Bool) {
        guard demo != isDemo else { return }
        clear()
        isDemo = demo
        if demo { showSample(Self.sampleCities[0]) }
        else { status = "搜索并选择城市" }
    }

    func stop() {
        visible = false
        isDemo = false
        clear()
    }

    func clear() {
        cancelRequest()
        beforeSearch = nil
        clearReport()
        cities = []
        city = nil
        status = isDemo ? "演示模式" : "搜索并选择城市"
    }

    private func clearReport() {
        expiry?.cancel()
        expiry = nil
        report = nil
        updatedAt = nil
        isStale = false
    }

    private func cancelRequest() {
        request?.cancel()
        request = nil
        isLoading = false
    }

    private func begin(_ message: String) -> Bool {
        let date = now()
        attempts.removeAll { date.timeIntervalSince($0) >= 86400 }
        guard attempts.count < 8000, attempts.suffix(8).filter({ date.timeIntervalSince($0) < 60 }).count < 8 else {
            status = WeatherFailure.limited.message
            return false
        }
        attempts.append(date)
        isLoading = true
        status = message
        return true
    }

    func search(_ query: String) {
        guard visible || isDemo else { return }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if beforeSearch == nil {
            beforeSearch = isLoading ? "请求已取消，可重试" : status
        }
        cancelRequest()
        cities = []
        guard (2...80).contains(term.count), term.utf8.count <= 320,
              term.rangeOfCharacter(from: .controlCharacters) == nil else {
            status = "请输入 2 至 80 个字符的城市名"
            return
        }
        if isDemo {
            cities = Self.sampleCities
            status = "演示城市 · 不联网"
            return
        }
        guard begin("正在搜索城市…") else { return }
        request = Task { [weak self, api] in
            do {
                try Task.checkCancellation()
                let rows = try await api.search(term)
                guard !Task.isCancelled, let self else { return }
                self.cities = rows
                self.finish(rows.isEmpty ? "未找到城市，请换个名称" : "请选择城市")
            } catch {
                if !Task.isCancelled { self?.finish(WeatherFailure(error).message) }
            }
        }
    }

    func cancelSearch() {
        guard let previous = beforeSearch else { return }
        cancelRequest()
        cities = []
        beforeSearch = nil
        status = previous
        checkCache()
    }

    func select(_ selected: WeatherCity) {
        guard (visible || isDemo), cities.contains(selected) else { return }
        beforeSearch = nil
        cities = []
        cancelRequest()
        if isDemo { showSample(selected); return }
        if city != selected {
            clearReport()
            lastRefresh = nil
            city = selected
        } else {
            checkCache()
            if report != nil && !isStale { status = "已使用近期预报"; return }
        }
        refresh()
    }

    func refresh() {
        guard let city else { return }
        cancelSearch()
        if isDemo { showSample(city); return }
        guard visible, !isLoading else { return }
        checkCache()
        if let lastRefresh, now().timeIntervalSince(lastRefresh) < 2 {
            status = "请间隔 2 秒再刷新"
            return
        }
        guard begin("正在获取天气…") else { return }
        lastRefresh = now()
        request = Task { [weak self, api, now] in
            do {
                try Task.checkCancellation()
                let result = try await api.forecast(city, now: now)
                guard !Task.isCancelled, let self, self.city == city else { return }
                self.report = result
                self.updatedAt = now()
                self.finish(result.temperature == nil ? "当前气温暂缺" : "")
                self.checkCache()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.finish(WeatherFailure(error).message)
                self.checkCache()
            }
        }
    }

    private func finish(_ message: String) {
        request = nil
        isLoading = false
        status = message
    }

    // Only the selected city is cached. Never roll yesterday's figures onto today.
    private func checkCache() {
        expiry?.cancel()
        expiry = nil
        guard !isDemo, let updatedAt, let city else { return }
        let date = now()
        let age = date.timeIntervalSince(updatedAt)
        guard (0..<3600).contains(age),
              WeatherData.dates(date, zone: city.timezone).first?.id == report?.days.first?.id else {
            clearReport()
            if beforeSearch != nil { beforeSearch = "天气已过期，请刷新" }
            if !isLoading { status = "天气已过期，请刷新" }
            return
        }
        if isStale != (age >= 900) { isStale = age >= 900 }
        var calendar = Calendar(identifier: .gregorian)
        guard let zone = TimeZone(identifier: city.timezone) else { return }
        calendar.timeZone = zone
        let midnight = calendar.dateInterval(of: .day, for: date)?.end.timeIntervalSince(date) ?? 3600
        let delay = max(0.05, min(midnight, (isStale ? 3600 : 900) - age))
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay), clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            self?.checkCache()
        }
    }

    private static let sampleCities = [
        WeatherCity(id: -1, name: "杭州", detail: "浙江 · 中国", latitude: 0, longitude: 0, timezone: "Asia/Shanghai"),
        WeatherCity(id: -2, name: "成都", detail: "四川 · 中国", latitude: 0, longitude: 0, timezone: "Asia/Shanghai")
    ]

    private func showSample(_ selected: WeatherCity) {
        let date = now()
        let delta = selected.id == -1 ? 0.0 : -4.0
        let days = WeatherData.dates(date, zone: selected.timezone).enumerated().map { index, day in
            let sky = WeatherData.condition([2, 0, 61, 3, 1][index])
            return WeatherDay(id: day.id, label: day.label, symbol: sky.symbol, summary: sky.summary,
                              high: [26, 28, 22, 23, 25][index] + delta, low: [17, 18, 15, 16, 17][index] + delta,
                              rain: [10, 0, 75, 30, 15][index])
        }
        city = selected
        updatedAt = date
        report = WeatherReport(temperature: 23 + delta, apparent: 24 + delta, humidity: 62, wind: 9.2,
                               summary: "多云", symbol: "cloud.sun.fill", days: days)
        status = "演示数据"
    }

    static func selfTest() -> [String] {
        let model = WeatherModel()
        model.setDemo(true)
        guard model.report?.days.count == 5, model.report?.days[1].rain == 0 else { return ["天气演示异常"] }
        model.setDemo(false)
        return model.report == nil && model.city == nil && !model.isLoading &&
            !model.status.contains("演示") ? [] : ["天气演示未清理"]
    }
}
