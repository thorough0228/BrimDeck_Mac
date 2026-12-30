import Foundation

enum WeatherData {
    private typealias Object = [String: Any]

    private static func object(_ data: Data) throws -> Object {
        guard let result = try? JSONSerialization.jsonObject(with: data) as? Object,
              result["error"] as? Bool != true else { throw WeatherFailure.invalid }
        return result
    }

    private static func text(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 100, clean.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return clean
    }

    private static func number(_ value: Any?, _ range: ClosedRange<Double>) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              range.contains(n.doubleValue) else { return nil }
        return n.doubleValue
    }

    private static func integer(_ value: Any?, max: Double = 100) -> Int? {
        number(value, 0...max).flatMap { Int(exactly: $0) }
    }

    static func cities(_ data: Data) throws -> [WeatherCity] {
        let root = try object(data)
        // A zero-match response can omit results entirely.
        if root["results"] == nil, root["generationtime_ms"] is NSNumber { return [] }
        guard let rows = root["results"] as? [Any] else { throw WeatherFailure.invalid }
        var cities: [WeatherCity] = []
        for case let row as Object in rows.prefix(8) {
            guard let id = integer(row["id"], max: 9e15),
                  let name = text(row["name"]), let zone = text(row["timezone"]),
                  TimeZone(identifier: zone) != nil, let lat = number(row["latitude"], -90...90),
                  let lon = number(row["longitude"], -180...180),
                  !cities.contains(where: { $0.id == id }) else { continue }
            var parts: [String] = []
            for key in ["admin3", "admin2", "admin1", "country"] {
                if let value = text(row[key]), value != name, !parts.contains(value) { parts.append(value) }
            }
            let detail = parts.isEmpty ? text(row["country_code"]) ?? zone : parts.joined(separator: " · ")
            cities.append(WeatherCity(id: id, name: name, detail: detail, latitude: lat, longitude: lon, timezone: zone))
        }
        if !rows.isEmpty && cities.isEmpty { throw WeatherFailure.invalid }
        return cities
    }

    static func dates(_ now: Date, zone: String) -> [(id: String, label: String)] {
        guard let tz = TimeZone(identifier: zone) else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz
        let start = calendar.startOfDay(for: now)
        let labels = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return (0..<5).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let id = String(format: "%04d-%02d-%02d", calendar.component(.year, from: day),
                            calendar.component(.month, from: day), calendar.component(.day, from: day))
            return (id, offset == 0 ? "今天" : labels[calendar.component(.weekday, from: day) - 1])
        }
    }

    static func report(_ data: Data, city: WeatherCity, now: Date) throws -> WeatherReport {
        let root = try object(data)
        let dates = dates(now, zone: city.timezone)
        guard let today = dates.first, let zone = TimeZone(identifier: city.timezone) else { throw WeatherFailure.invalid }
        if let returned = root["timezone"] {
            guard let id = text(returned), let tz = TimeZone(identifier: id),
                  tz.secondsFromGMT(for: now) == zone.secondsFromGMT(for: now) else { throw WeatherFailure.invalid }
        }
        let expected = ["temperature_2m": "°C", "apparent_temperature": "°C", "wind_speed_10m": "km/h",
                        "relative_humidity_2m": "%", "temperature_2m_max": "°C", "temperature_2m_min": "°C",
                        "precipitation_probability_max": "%", "weather_code": "wmo code", "time": "iso8601"]
        for name in ["current_units", "daily_units"] where root[name] != nil {
            guard let units = root[name] as? Object else { throw WeatherFailure.invalid }
            for (key, unit) in expected where units[key] != nil {
                guard text(units[key])?.lowercased() == unit.lowercased() else { throw WeatherFailure.invalid }
            }
        }
        var current = root["current"] as? Object ?? [:]
        let time = text(current["time"]) ?? ""
        let hour = Int(time.dropFirst(11).prefix(2)) ?? -1
        let minute = Int(time.suffix(2)) ?? -1
        if !(0..<24).contains(hour) || !(0..<60).contains(minute) ||
            time != today.id + String(format: "T%02d:%02d", hour, minute) {
            current = [:]
        }
        let daily = root["daily"] as? Object ?? [:]
        let keys = daily["time"] as? [Any] ?? []
        let days = dates.map { date -> WeatherDay in
            let matches = keys.indices.filter { keys[$0] as? String == date.id }
            // Never shift later readings across a gap or choose between duplicate dates.
            func field(_ name: String) -> Any? {
                guard matches.count == 1, let i = matches.first, let values = daily[name] as? [Any],
                      values.indices.contains(i) else { return nil }
                return values[i]
            }
            let condition = condition(integer(field("weather_code")))
            let high = number(field("temperature_2m_max"), -110...80)
            let low = number(field("temperature_2m_min"), -110...80)
            let inverted = (high ?? .infinity) < (low ?? -.infinity)
            return WeatherDay(id: date.id, label: date.label, symbol: condition.symbol, summary: condition.summary,
                              high: inverted ? nil : high, low: inverted ? nil : low,
                              rain: integer(field("precipitation_probability_max")))
        }
        let sky = condition(integer(current["weather_code"]), night: integer(current["is_day"]) == 0)
        let report = WeatherReport(temperature: number(current["temperature_2m"], -110...80),
                                   apparent: number(current["apparent_temperature"], -150...150),
                                   humidity: integer(current["relative_humidity_2m"]),
                                   wind: number(current["wind_speed_10m"], 0...500),
                                   summary: sky.summary, symbol: sky.symbol, days: days)
        guard report.temperature != nil || report.apparent != nil || report.humidity != nil ||
              report.wind != nil || sky.summary != "未知" ||
              days.contains(where: { $0.high != nil || $0.low != nil || $0.rain != nil || $0.summary != "未知" })
        else { throw WeatherFailure.invalid }
        return report
    }

    static func condition(_ code: Int?, night: Bool = false) -> (summary: String, symbol: String) {
        switch code {
        case 0: return ("晴", night ? "moon.stars.fill" : "sun.max.fill")
        case 1: return ("少云", night ? "cloud.moon.fill" : "cloud.sun.fill")
        case 2: return ("多云", night ? "cloud.moon.fill" : "cloud.sun.fill")
        case 3: return ("阴", "cloud.fill")
        case 45, 48: return ("雾", "cloud.fog.fill")
        case 51, 53, 55: return ("毛毛雨", "cloud.drizzle.fill")
        case 56, 57, 66, 67: return ("冻雨", "cloud.sleet.fill")
        case 61: return ("小雨", "cloud.rain.fill")
        case 63: return ("中雨", "cloud.rain.fill")
        case 65: return ("大雨", "cloud.heavyrain.fill")
        case 71, 73, 75, 77: return ("降雪", "cloud.snow.fill")
        case 80, 81, 82: return ("阵雨", "cloud.rain.fill")
        case 85, 86: return ("阵雪", "cloud.snow.fill")
        case 95, 97: return ("雷雨", "cloud.bolt.rain.fill")
        case 96, 99: return ("雷暴冰雹", "cloud.hail.fill")
        default: return ("未知", "questionmark.circle")
        }
    }
}
