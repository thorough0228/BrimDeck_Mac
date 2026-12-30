import Foundation

@MainActor
private final class WeatherStub {
    var urls: [URL] = []
    var replies: [CheckedContinuation<Data, Error>] = []
    func fetch(_ url: URL) async throws -> Data {
        urls.append(url)
        return try await withCheckedThrowingContinuation { replies.append($0) }
    }
    func send(_ value: String, at index: Int = 0) {
        replies.remove(at: index).resume(returning: Data(value.utf8))
    }
    func fail(_ code: URLError.Code) {
        replies.removeFirst().resume(throwing: URLError(code))
    }
}

@MainActor
enum WeatherChecks {
    static let cities = """
    {"results":[
      {"id":1,"name":"新城","admin1":"甲省","country":"中国","timezone":"Asia/Shanghai","latitude":30,"longitude":110},
      {"id":2,"name":"新城","admin1":"乙省","country":"中国","timezone":"Asia/Shanghai","latitude":40,"longitude":120},
      {"id":3,"name":"缺坐标","timezone":"Asia/Shanghai","latitude":true,"longitude":0},
      {"id":4,"name":"错误时区","timezone":"No/Zone","latitude":12,"longitude":0}
    ]}
    """
    static let forecast = """
    {"timezone":"Asia/Shanghai","current_units":{"temperature_2m":"°C","wind_speed_10m":"km/h","weather_code":"wmo code"},
     "daily_units":{"temperature_2m_max":"°C","precipitation_probability_max":"%"},
     "current":{"time":"2026-12-31T23:45","temperature_2m":0,"relative_humidity_2m":true,
                "apparent_temperature":-1.5,"wind_speed_10m":0,"weather_code":0,"is_day":0},
     "daily":{"time":["2026-12-31","2027-01-02","2027-01-03","2027-01-04"],
              "weather_code":[2,95,99,100],"temperature_2m_max":[0,9,8,null],
              "temperature_2m_min":[-4,null,12],"precipitation_probability_max":[0,60,103,20.5]}}
    """

    static func run() async throws {
        let rows = try WeatherData.cities(Data(cities.utf8))
        precondition(rows.count == 2 && rows[0].detail != rows[1].detail && rows[0].name == rows[1].name)
        let empty = try WeatherData.cities(Data(#"{"generationtime_ms":1}"#.utf8))
        precondition(empty.isEmpty)
        let clock = TestClock()
        func parse(_ string: String) throws -> WeatherReport {
            try WeatherData.report(Data(string.utf8), city: rows[0], now: clock.now())
        }
        let report = try parse(forecast)
        precondition(report.temperature == 0 && report.wind == 0 && report.humidity == nil && report.apparent == -1.5)
        precondition(report.symbol == "moon.stars.fill" && report.days.map(\.id) ==
                     ["2026-12-31", "2027-01-01", "2027-01-02", "2027-01-03", "2027-01-04"])
        precondition(report.days.map(\.high) == [0, nil, 9, nil, nil] && report.days.map(\.rain) == [0, nil, 60, nil, nil])
        precondition(report.days[2].summary == "雷雨" && report.days[4].summary == "未知")
        for invalid in ["{}", "null", "bad", forecast.replacingOccurrences(of: "°C", with: "°F"),
                        forecast.replacingOccurrences(of: "km/h", with: "mph"),
                        forecast.replacingOccurrences(of: "Asia/Shanghai", with: "America/New_York")] {
            precondition((try? parse(invalid)) == nil)
        }
        for invalidTime in ["2027-01-01T00:00", "2026-12-31T99:90", ""] {
            let data = try parse(forecast.replacingOccurrences(of: "2026-12-31T23:45", with: invalidTime))
            precondition(data.temperature == nil && data.wind == nil && data.days[0].rain == 0)
        }
        let missing = try parse(forecast.replacingOccurrences(of: #""time":"2026-12-31T23:45","#, with: ""))
        precondition(missing.temperature == nil && missing.summary == "未知")
        let duplicate = try parse(forecast.replacingOccurrences(of: "2027-01-04", with: "2027-01-02"))
        precondition(duplicate.days[2].high == nil && duplicate.days[2].rain == nil)
        let dst = ISO8601DateFormatter().date(from: "2026-11-01T06:30:00Z")!
        precondition(WeatherData.dates(dst, zone: "America/New_York").last?.id == "2026-11-05")
        print("PASS · 同名、当地日期、跨年、夏令时、缺日、重复、WMO、零值、单位与实况时间")

        for (code, length, failure) in [(429, 0, WeatherFailure.limited), (302, 0, .unavailable),
                                         (500, 0, .unavailable), (200, OpenMeteo.maxBytes + 1, .tooLarge)] {
            do { try OpenMeteo.validate(status: code, length: Int64(length)); fatalError() }
            catch { precondition(WeatherFailure(error) == failure) }
        }
        do {
            _ = try await OpenMeteo(fetch: { _ in Data(count: OpenMeteo.maxBytes + 1) }).search("北京")
            fatalError()
        } catch { precondition(WeatherFailure(error) == .tooLarge) }

        let stub = WeatherStub()
        let model = WeatherModel(api: OpenMeteo(fetch: { url in try await stub.fetch(url) }),
                                 now: { clock.now() })
        model.search("隐藏")
        model.setVisible(true)
        model.search(" ")
        precondition(!model.isLoading && stub.urls.isEmpty)
        model.search("旧城")
        await eventually { stub.replies.count == 1 }
        model.search("新城+&x=1")
        await eventually { stub.replies.count == 2 }
        let url = stub.urls[1]
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(url.scheme == "https" && url.host == "geocoding-api.open-meteo.com" &&
                     fields.first?.value == "新城+&x=1" && !fields.contains { $0.name == "x" })
        stub.send(cities, at: 1)
        await eventually { !model.isLoading }
        stub.send(#"{"results":[]}"#)
        precondition(model.cities == rows && model.city == nil)
        model.select(rows[0])
        await eventually { stub.replies.count == 1 }
        precondition(stub.urls.last?.host == "api.open-meteo.com" && !stub.urls.last!.absoluteString.contains("name="))
        model.search("新城")
        await eventually { stub.replies.count == 2 }
        stub.send(cities, at: 1)
        await eventually { !model.isLoading }
        model.select(rows[1])
        await eventually { stub.replies.count == 2 }
        stub.send(forecast, at: 1)
        await eventually { !model.isLoading }
        stub.send(forecast.replacingOccurrences(of: #""temperature_2m":0"#, with: #""temperature_2m":34"#))
        try await Task.sleep(for: .milliseconds(10))
        precondition(model.city == rows[1] && model.report == report && model.updatedAt == clock.now())
        model.refresh()
        precondition(!model.isLoading && stub.replies.isEmpty)
        clock.advance(3)
        model.refresh()
        await eventually { stub.replies.count == 1 }
        stub.fail(.timedOut)
        await eventually { !model.isLoading }
        precondition(model.status.contains("超时") && model.report == report)
        let earlier = model.status
        model.search("新城")
        await eventually { stub.replies.count == 1 }
        stub.send(cities)
        await eventually { !model.isLoading }
        model.cancelSearch()
        precondition(model.status == earlier && model.cities.isEmpty && model.report == report)
        model.search("换城")
        await eventually { stub.replies.count == 1 }
        model.cancelSearch()
        stub.send(cities)
        try await Task.sleep(for: .milliseconds(10))
        precondition(model.city == rows[1] && model.report == report && model.status == earlier && model.cities.isEmpty)
        clock.advance(120)
        model.setVisible(true)
        precondition(model.report == nil && model.updatedAt == nil && model.status.contains("刷新"))
        print("PASS · HTTPS、查询编码、限量、乱序、切城、刷新失败、TTL 内跨午夜清理")

        model.refresh()
        await eventually { stub.replies.count == 1 }
        stub.fail(.notConnectedToInternet)
        await eventually { !model.isLoading }
        precondition(model.report == nil && model.status.contains("断开"))
        clock.advance(5)
        model.refresh()
        await eventually { stub.replies.count == 1 }
        stub.send(forecast.replacingOccurrences(of: "2026-12-31", with: "2027-01-01"))
        await eventually { !model.isLoading }
        precondition(!model.isStale && model.report != nil)
        clock.advance(900)
        model.setVisible(true)
        precondition(model.isStale && model.report != nil)
        clock.advance(2700)
        model.setVisible(true)
        precondition(model.report == nil && !model.isStale)
        model.refresh()
        await eventually { stub.replies.count == 1 }
        model.setVisible(false)
        stub.send(forecast)
        model.setDemo(true)
        let count = stub.urls.count
        model.search("模拟")
        model.select(model.cities.last!)
        model.refresh()
        try await Task.sleep(for: .milliseconds(10))
        precondition(stub.urls.count == count && model.city?.id == -2 && !model.isLoading)
        model.setDemo(false)
        model.setVisible(true)
        for _ in 0..<7 {
            model.search("新城")
            await eventually { stub.replies.count == 1 }
            model.clear()
            stub.send(cities)
        }
        model.search("限频")
        precondition(!model.isLoading && model.status.contains("频繁") && model.cities.isEmpty)
        model.stop()
        print("PASS · 离线重试、缓存过期、隐藏取消、演示隔离、清除与限频")
    }
}
