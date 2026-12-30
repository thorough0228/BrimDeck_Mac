import Foundation

enum WeatherFailure: String, Error {
    case invalid, tooLarge, limited, unavailable, timeout, offline

    init(_ error: Error) {
        if let failure = error as? Self { self = failure }
        else if let network = error as? URLError {
            switch network.code {
            case .timedOut: self = .timeout
            case .notConnectedToInternet, .networkConnectionLost: self = .offline
            default: self = .unavailable
            }
        } else { self = .unavailable }
    }

    var message: String {
        switch self {
        case .invalid: return "数据不完整，请稍后重试"
        case .tooLarge: return "响应过大，已停止读取"
        case .limited: return "请求频繁，请稍后重试"
        case .timeout: return "请求超时，请重试"
        case .offline: return "网络已断开，请联网后重试"
        case .unavailable: return "服务暂不可用，请稍后重试"
        }
    }
}

private final class DirectWeatherRequest: NSObject, URLSessionTaskDelegate {
    // A redirect must not forward a query or coordinates to another origin.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct OpenMeteo: Sendable {
    typealias Fetch = @Sendable (URL) async throws -> Data
    private let fetch: Fetch
    static let maxBytes = 256 * 1024

    init(fetch: @escaping Fetch = { try await OpenMeteo.download($0) }) {
        self.fetch = fetch
    }

    private static func download(_ url: URL) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: DirectWeatherRequest(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse else { throw WeatherFailure.invalid }
            try validate(status: http.statusCode, length: response.expectedContentLength)
            var data = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                guard data.count < maxBytes else { throw WeatherFailure.tooLarge }
                data.append(byte)
            }
            return data
        } onCancel: { session.invalidateAndCancel() }
    }

    static func validate(status: Int, length: Int64) throws {
        guard status != 429 else { throw WeatherFailure.limited }
        guard status == 200 else { throw WeatherFailure.unavailable }
        guard length <= maxBytes else { throw WeatherFailure.tooLarge }
    }

    private func request(host: String, path: String, fields: [(String, String)]) async throws -> Data {
        var url = URLComponents()
        url.scheme = "https"
        url.host = host
        url.path = path
        url.queryItems = fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let endpoint = url.url else { throw WeatherFailure.invalid }
        let data = try await fetch(endpoint)
        try Task.checkCancellation()
        guard data.count <= Self.maxBytes else { throw WeatherFailure.tooLarge }
        return data
    }

    func search(_ query: String) async throws -> [WeatherCity] {
        let data = try await request(host: "geocoding-api.open-meteo.com", path: "/v1/search", fields: [
            ("name", query), ("language", "zh"), ("count", "8"), ("format", "json")
        ])
        return try WeatherData.cities(data)
    }

    func forecast(_ city: WeatherCity, now: @Sendable () -> Date) async throws -> WeatherReport {
        let data = try await request(host: "api.open-meteo.com", path: "/v1/forecast", fields: [
            ("latitude", String(city.latitude)), ("longitude", String(city.longitude)),
            ("timezone", city.timezone), ("forecast_days", "5"), ("temperature_unit", "celsius"),
            ("wind_speed_unit", "kmh"),
            ("current", "temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day"),
            ("daily", "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max")
        ])
        return try WeatherData.report(data, city: city, now: now())
    }
}
