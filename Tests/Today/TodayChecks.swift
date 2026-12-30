import Foundation

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = ISO8601DateFormatter().date(from: "2026-12-31T15:58:00Z")!
    func now() -> Date { lock.withLock { date } }
    func advance(_ seconds: Double) { lock.withLock { date.addTimeInterval(seconds) } }
}

@MainActor
func eventually(_ test: () -> Bool, file: StaticString = #fileID, line: UInt = #line) async {
    for _ in 0..<1000 {
        if test() { return }
        try? await Task.sleep(for: .milliseconds(2))
    }
    fatalError("Timeout", file: file, line: line)
}

@main @MainActor
struct TodayChecks {
    static func main() async {
        if CommandLine.arguments.dropFirst().elementsEqual(["--live-weather"]) {
            do {
                let api = OpenMeteo()
                let cities = try await api.search("北京")
                guard let city = cities.first(where: { $0.timezone == "Asia/Shanghai" &&
                    (39...41).contains($0.latitude) && (115...118).contains($0.longitude) })
                else { throw WeatherFailure.invalid }
                let result = try await api.forecast(city, now: { Date() })
                guard result.temperature != nil, result.days.count == 5,
                      result.days.allSatisfy({ $0.high != nil && $0.low != nil && $0.rain != nil })
                else { throw WeatherFailure.invalid }
                print("PASS")
            } catch {
                print("FAIL · " + WeatherFailure(error).rawValue)
                exit(1)
            }
            return
        }
        precondition(CommandLine.arguments.count == 1)
        precondition(WeatherModel.selfTest().isEmpty && InboxModel.selfTest().isEmpty)
        do {
            try await PlannerChecks.run()
            try await WeatherChecks.run()
            await InboxChecks.run()
        } catch {
            print("FAIL · " + WeatherFailure(error).rawValue)
            exit(1)
        }
    }
}
