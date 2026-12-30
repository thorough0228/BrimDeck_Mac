import Foundation

extension OfflineIntegrationTests {
    @MainActor
    static func checkCustomUsage() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/md-usage-" + UUID().uuidString, isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let url = root.appendingPathComponent("agent.json")
        let file = CustomUsageAgent(name: "测试助手", fileURL: url)
        var manual = CustomUsageAgent(name: "  My Tool  ", remainingPercent: 0)
        precondition(manual.name == "My Tool" && manual.validationError(in: [manual]) == nil)
        for invalid in ["", "  ", "mytool", "MY   tool", "Ｃodex", "C l a u d e", "Claude Code", "A\nB",
                        String(repeating: "长", count: 25)] {
            precondition(CustomUsageAgent(name: invalid, remainingPercent: 30).validationError(in: [manual]) != nil)
        }
        for value in [-0.0001, 100.01, .infinity, .nan] {
            precondition(CustomUsageAgent(name: "test", remainingPercent: value).validationError(in: []) != nil)
        }
        for wrong in ["https://example.invalid/not-read.json", "file://remote/agent.json", "file:///foo.txt"] {
            precondition(CustomUsageAgent(name: "test", fileURL: URL(string: wrong)!).validationError(in: []) != nil)
        }
        precondition(CustomUsageAgent(name: "test").validationError(in: []) != nil)
        precondition(CustomUsageAgent(name: "test", fileURL: url, remainingPercent: 45).validationError(in: []) != nil)
        let roundtrip = try JSONDecoder().decode([CustomUsageAgent].self, from: JSONEncoder().encode([file, manual]))
        precondition(roundtrip == [file, manual])

        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func parse(_ string: String, age: TimeInterval = 0) -> CustomUsageSnapshot {
            CustomUsageFile.decode(Data(string.utf8), modified: now.addingTimeInterval(-age), now: now)
        }
        let sample = parse(#"{"remainingPercent":0,"todayTokens":0,"weekTokens":1234,"resetsAt":"2029-03-01T10:00:00Z"}"#)
        precondition(sample.remainingPercent == 0 && sample.todayTokens == 0 && sample.weekTokens == 1234)
        precondition(sample.resetsAt != nil && sample.message == nil)
        precondition(parse(#"{"remainingPercent":100,"resetsAt":1700000123}"#).remainingPercent == 100)
        precondition(parse(#"{"remainingPercent":78}"#, age: 900).remainingPercent == nil)
        precondition(parse(#"{"remainingPercent":78}"#, age: -900).remainingPercent == nil)
        for invalid in [
            #""#, #"{}"#, #"[]"#, #"{"remainingPercent":true}"#, #"{"remainingPercent":"13"}"#,
            #"{"remainingPercent":-1}"#, #"{"remainingPercent":100.1}"#, #"{"remainingPercent":null}"#,
            #"{"remainingPercent":1,"resetsAt":1700000000}"#, #"{"remainingPercent":1,"resetsAt":"bad"}"#,
            #"{"remainingPercent":1,"todayTokens":true}"#, #"{"remainingPercent":1,"weekTokens":-8}"#,
            #"{"remainingPercent":1,"todayTokens":1.5}"#
        ] {
            let failed = parse(invalid)
            precondition(failed.remainingPercent == nil && failed.message != nil)
        }
        print("PASS · custom counters, names, persistence, 0 and 100, invalid fields, expiry and clock skew")

        let store = CustomUsageStore()
        precondition(store.snapshots.isEmpty)
        store.configure([manual])
        precondition(store.snapshots[manual.id]?.valid(at: .distantFuture).remainingPercent == 0)
        manual.remainingPercent = 100
        store.configure([manual])
        precondition(store.snapshots[manual.id]?.remainingPercent == 100)
        func settle() async throws {
            for _ in 0..<100 where store.snapshots[file.id]?.isRefreshing == true {
                try await Task.sleep(for: .milliseconds(10))
            }
            precondition(store.snapshots[file.id]?.isRefreshing == false)
        }
        try Data(#"{"remainingPercent":78}"#.utf8).write(to: url)
        store.configure([manual, file])
        try await settle()
        precondition(store.snapshots.count == 2 && store.snapshots[file.id]?.remainingPercent == 78)
        try Data(#"{"remainingPercent":5.25}"#.utf8).write(to: url, options: .atomic)
        store.refresh()
        try await settle()
        precondition(store.snapshots[file.id]?.remainingPercent == 5.25)
        try files.removeItem(at: url)
        store.refresh()
        try await settle()
        precondition(store.snapshots[file.id]?.message != nil && store.snapshots[file.id]?.remainingPercent == nil)
        store.configure([manual])
        precondition(store.snapshots[file.id] == nil && store.snapshots.count == 1)
        store.stop()
        precondition(store.snapshots.isEmpty)

        try Data(repeating: 32, count: 65_537).write(to: url)
        let oversized = await CustomUsageFile.read(url)
        precondition(oversized.message?.contains("64") == true)
        let link = root.appendingPathComponent("link.json")
        try files.createSymbolicLink(at: link, withDestinationURL: url)
        let rejected = await CustomUsageFile.read(link)
        precondition(rejected.remainingPercent == nil && rejected.message != oversized.message)
        print("PASS · selected file, multiple agents, edit, replace, refresh, deletion, size and link rejection")

        let gate = HeldUsage()
        let pending = CustomUsageStore { url in await gate.wait(url) }
        let paused = CustomUsageAgent(id: manual.id, name: "My Tool", fileURL: url)
        for shouldStop in [false, true] {
            pending.configure([paused])
            for _ in 0..<100 {
                if await gate.active { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            if shouldStop { pending.stop() } else { pending.configure([manual]) }
            await gate.respond()
            try await Task.sleep(for: .milliseconds(10))
            if shouldStop { precondition(pending.snapshots.isEmpty) }
            else { precondition(pending.snapshots[manual.id]?.remainingPercent == 100) }
        }
        try Data(#"{"remainingPercent":94}"#.utf8).write(to: url, options: .atomic)
        let automatic = CustomUsageStore(interval: 0.15)
        automatic.configure([file])
        for _ in 0..<100 where automatic.snapshots[file.id]?.remainingPercent != 94 {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(automatic.snapshots[file.id]?.remainingPercent == 94)
        try Data(#"{"remainingPercent":0}"#.utf8).write(to: url, options: .atomic)
        for _ in 0..<120 where automatic.snapshots[file.id]?.remainingPercent != 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(automatic.snapshots[file.id]?.remainingPercent == 0)
        automatic.stop()
        print("PASS · custom automatic refresh, ignored late file completions after edit and stop")
    }
}

private actor HeldUsage {
    private var held: CheckedContinuation<CustomUsageSnapshot, Never>?
    var active: Bool { held != nil }
    func wait(_ url: URL) async -> CustomUsageSnapshot {
        await withCheckedContinuation { held = $0 }
    }
    func respond() {
        precondition(held != nil)
        held?.resume(returning: .init(remainingPercent: 1))
        held = nil
    }
}
