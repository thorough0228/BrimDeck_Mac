import AppKit

@MainActor private final class MockBoard: TransferPasteboard {
    var mode: BoardAccess = .allowed
    var accesses = 0, counters = 0, captures = 0, writes = 0
    var changes = 0
    var value: ClipPayload?
    var references: [URL] = []
    var failWrite = false
    var failRead = false
    var mutateOnRead = false
    var touches: Int { accesses + counters + captures + writes }
    var access: BoardAccess { accesses += 1; return mode }
    var changeCount: Int { counters += 1; return changes }

    func publish(_ newValue: ClipPayload?) {
        changes += 1
        value = newValue
    }

    func capture() throws -> ClipPayload? {
        captures += 1
        if failRead { throw BoardFailure.changed }
        if mutateOnRead { changes += 1 }
        return value
    }

    func write(_ payload: ClipPayload) -> Bool {
        writes += 1
        if failWrite { return false }
        publish(payload)
        return true
    }

    func writeFiles(_ urls: [URL]) -> Bool {
        writes += 1
        if failWrite { return false }
        references = urls
        publish(nil)
        return true
    }
}

@MainActor private final class Fixture {
    let board = MockBoard()
    var foreground: String? = "org.example.Writer"
    var lookups = 0
    var revealed: [URL] = []
    var date = Date(timeIntervalSinceReferenceDate: 100_000)
    lazy var model = TransferModel(device: board, now: { [unowned self] in self.date },
        frontmostID: { [unowned self] in self.lookups += 1; return self.foreground },
        reveal: { [unowned self] url in self.revealed.append(url) })
}

@main @MainActor
struct TransferChecks {
    static func main() async throws {
        let root = Bundle.main.executableURL!.deletingLastPathComponent()
            .appendingPathComponent("synthetic-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let errors = TransferModel.selfTest()
        precondition(errors.isEmpty, errors.joined(separator: ", "))
        try await permissions()
        try await automaticExpiry()
        try nativePayloads()
        exclusions()
        history()
        capacity()
        try shelf(root)
        try isolation(root)
        try preferences(root)
        print("PASS · transfer model and synthetic demo, no general pasteboard or real workspace used")
    }

    private static func preferences(_ root: URL) throws {
        var saved: Any?
        var reads = 0
        func fixture() -> Fixture {
            let f = Fixture()
            f.model.usePreferences(read: { reads += 1; return saved }, save: { saved = $0 })
            return f
        }
        let demo = fixture()
        demo.model.setDemo(true)
        demo.model.start()
        demo.model.setRetention(15)
        demo.model.stop()
        precondition(reads == 0 && saved == nil)

        let first = fixture()
        first.model.start()
        first.board.publish(.text("private sample"))
        first.model.captureNow()
        first.model.toggleFavorite(first.model.clips[0].id)
        first.model.addFiles([root])
        first.model.setMonitoring(true)
        first.model.excludeApp("org.example.Writer")
        first.model.setRetention(15)
        let data = saved as! Data
        let keys = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(Set(keys.keys) == ["retentionMinutes", "excludedApps"])
        first.model.setDemo(true)
        first.model.excludeApp("org.example.demo")
        first.model.setRetention(1440)
        first.model.stop()
        precondition(saved as? Data == data)

        let second = fixture()
        second.model.start()
        precondition(second.board.touches == 0 && !second.model.monitoring && !second.model.privacyBlocked)
        precondition(second.model.retentionMinutes == 15 && second.model.excludedApps == ["org.example.writer"])
        precondition(second.model.clips.isEmpty && second.model.files.isEmpty)
        second.model.captureNow()
        precondition(second.board.captures == 0)
        second.model.includeApp("org.example.writer")
        second.model.stop()
        second.model.start()
        precondition(second.model.excludedApps.isEmpty && second.model.retentionMinutes == 15)
        second.model.stop()

        let bad: [Any] = [true, Data("bad".utf8), Data(count: 32769),
                          Data(#"{"excludedApps":["broken"],"retentionMinutes":60}"#.utf8),
                          Data(#"{"excludedApps":[],"retentionMinutes":0}"#.utf8)]
        for corrupt in bad {
            saved = corrupt
            let broken = fixture()
            broken.model.start()
            broken.model.setMonitoring(true)
            broken.model.captureNow()
            broken.model.setRetention(1440)
            broken.model.excludeApp("org.example.new")
            precondition(!broken.model.monitoring && broken.board.touches == 0 && broken.model.privacyBlocked)
            broken.model.setDemo(true)
            precondition(!broken.model.privacyBlocked)
            broken.model.resetPrivacyPreferences()
            broken.model.setDemo(false)
            precondition(broken.model.privacyBlocked)
            broken.model.resetPrivacyPreferences()
            precondition(!broken.model.privacyBlocked && !broken.model.monitoring && broken.board.touches == 0)
            broken.model.stop()
            broken.model.start()
            precondition(!broken.model.privacyBlocked && broken.model.retentionMinutes == 60)
            broken.model.stop()
        }
        print("PASS · only opt-in privacy preferences survive restart, demo isolation and fail-closed recovery")
    }

    private static func automaticExpiry() async throws {
        let fixture = Fixture()
        let model = fixture.model
        model.start()
        defer { model.stop() }
        fixture.board.publish(.text("expiry"))
        model.captureNow()
        precondition(model.expiryDeadline == fixture.date.addingTimeInterval(3600))
        for offset in stride(from: 60, through: 600, by: 60) {
            precondition(model.expiryDeadline! > fixture.date.addingTimeInterval(Double(offset)))
        }
        print("PASS · 600 simulated seconds, no minute polling, next expiry at 3600 s")
        fixture.date.addTimeInterval(899.8)
        model.setRetention(15)
        precondition(model.clips.count == 1)
        let before = fixture.board.touches
        fixture.date.addTimeInterval(1)
        for _ in 0..<40 where !model.clips.isEmpty { try await Task.sleep(for: .milliseconds(25)) }
        precondition(model.clips.isEmpty && fixture.board.touches == before)
        precondition(model.expiryDeadline == nil)
        fixture.board.publish(.text("cancel"))
        model.captureNow()
        precondition(model.expiryDeadline != nil)
        model.stop()
        precondition(model.expiryDeadline == nil)
        print("PASS · scheduled cleanup without active monitoring or clipboard access")
    }

    private static func nativePayloads() throws {
        // Unpublished items only. No connection to a system pasteboard is needed.
        let text = NSPasteboardItem()
        text.setString("0", forType: .string)
        let zero = try TransferBoard.decode([text])
        precondition(zero == .text("0"))
        for raw in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                    "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword", "public.file-url"] {
            let marker = NSPasteboardItem()
            marker.setData(Data(), forType: .init(raw))
            let skipped = try TransferBoard.decode([text, marker])
            precondition(skipped == nil)
        }
        let image = NSPasteboardItem()
        image.setData(TransferDemo.thumbnail()!, forType: .png)
        guard case .png(let data) = try TransferBoard.decode([image]) else { preconditionFailure() }
        precondition(!data.isEmpty)
        precondition(TransferBoard.textLimit == TransferPolicy.maxTextBytes)
        precondition(TransferBoard.imageLimit == TransferPolicy.maxImageBytes)
        print("PASS · native decoding of in-memory text, sensitive markers, file URLs and generated PNG")
    }

    private static func permissions() async throws {
        let fixture = Fixture()
        let model = fixture.model, board = fixture.board
        board.value = .text("before")
        model.setMonitoring(true)
        model.captureNow()
        model.copyClip(UUID())
        model.addFiles([URL(fileURLWithPath: "/ignored", isDirectory: false)])
        model.poll()
        precondition(board.touches == 0 && model.files.isEmpty)
        model.start()
        model.start()
        model.poll()
        precondition(!model.monitoring && board.touches == 0 && fixture.lookups == 0)
        board.mode = .manual
        model.setMonitoring(true)
        model.poll()
        precondition(!model.monitoring && board.captures == 0 && board.counters == 0 && fixture.lookups == 0)
        model.captureNow()
        precondition(board.captures == 1 && model.clips.count == 1)
        board.mode = .denied
        model.captureNow()
        model.setMonitoring(true)
        precondition(!model.monitoring && board.captures == 1)
        board.mode = .allowed
        board.changes = 0
        model.setMonitoring(true)
        model.poll()
        precondition(model.monitoring && board.captures == 1)
        board.publish(.text("0"))
        for _ in 0..<40 where board.captures == 1 { try await Task.sleep(for: .milliseconds(50)) }
        precondition(board.captures == 2 && model.clips.first?.payload == .text("0"))
        board.mode = .manual
        board.publish(.text("after revocation"))
        model.poll()
        precondition(!model.monitoring && board.captures == 2)
        board.mode = .allowed
        model.setMonitoring(true)
        model.poll()
        precondition(board.captures == 2)
        board.mode = .denied
        model.poll()
        precondition(!model.monitoring)
        board.mode = .allowed
        model.setMonitoring(true)
        model.setMonitoring(false)
        let idle = board.touches
        model.poll()
        try await Task.sleep(for: .milliseconds(750))
        precondition(board.touches == idle)
        model.stop()
        model.captureNow()
        precondition(board.touches == idle && model.clips.isEmpty)
        print("PASS · inert init/start, manual only, change count zero, live timer, revocation and shutdown")
    }

    private static func exclusions() {
        let fixture = Fixture()
        let model = fixture.model, board = fixture.board
        model.start()
        defer { model.stop() }
        model.excludeApp("bad id")
        model.excludeApp("  Org.Example.Writer  ")
        model.excludeApp("org.example.writer")
        precondition(model.excludedApps == ["org.example.writer"])
        model.setMonitoring(true)
        for app in ["org.example.Writer", "org.example.Writer.Helper", "com.apple.Passwords",
                    "com.1password.1password", "com.bitwarden.desktop", "org.keepassxc.keepassxc", nil] {
            fixture.foreground = app
            board.publish(.text("skip"))
            model.poll()
        }
        fixture.foreground = "org.example.Other"
        model.captureNow()
        precondition(board.captures == 0 && model.clips.isEmpty)
        model.includeApp("ORG.EXAMPLE.WRITER")
        fixture.foreground = "org.example.Writer"
        board.publish(nil) // The native adapter reports sensitive markers and file references as nil.
        model.poll()
        model.poll()
        precondition(board.captures == 1 && model.clips.isEmpty)
        board.mutateOnRead = true
        board.publish(.text("changed"))
        model.captureNow()
        precondition(model.clips.isEmpty)
        board.mutateOnRead = false
        board.failRead = true
        model.captureNow()
        precondition(model.clips.isEmpty && !model.status.isEmpty)
        board.failRead = false
        board.publish(.text("allowed"))
        model.poll()
        precondition(model.clips.first?.payload == .text("allowed"))
        print("PASS · built-in and custom exclusions, unsupported data, failed and racing reads")
    }

    private static func history() {
        let fixture = Fixture()
        let model = fixture.model, board = fixture.board
        model.start()
        defer { model.stop() }
        model.setMonitoring(true)
        let text = String(repeating: "a", count: 222) + "Needle"
        board.publish(.text(text))
        model.poll()
        let original = model.clips[0]
        model.toggleFavorite(original.id)
        fixture.date.addTimeInterval(30)
        let png = TransferDemo.thumbnail()!
        for _ in 0..<2 {
            board.publish(.png(png))
            model.poll()
        }
        let imageID = model.clips[0].id
        board.publish(.text(text))
        model.poll()
        precondition(model.clips.count == 2 && model.clips.first?.id == original.id && model.clips[0].favorite)
        precondition(model.clips[0].createdAt == fixture.date)
        precondition(model.matches("needle", favoritesOnly: true).count == 1)
        precondition(model.matches("图片", favoritesOnly: false).first?.id == imageID)
        let reads = board.captures
        model.copyClip(imageID)
        model.poll()
        precondition(board.value == .png(png) && board.captures == reads && model.clips.first?.id == original.id)
        model.copyClip(original.id)
        model.poll()
        precondition(board.value == .text(text) && board.captures == reads)
        board.failWrite = true
        model.copyClip(imageID)
        precondition(model.status.contains("失败"))
        model.setRetention(15)
        model.setRetention(1)
        precondition(model.retentionMinutes == 15)
        fixture.date.addTimeInterval(899)
        model.expire()
        precondition(model.clips.count == 2)
        fixture.date.addTimeInterval(1)
        model.setRetention(1440)
        precondition(model.clips.isEmpty && model.retentionMinutes == 1440)
        board.publish(.text("short"))
        model.captureNow()
        fixture.date.addTimeInterval(3600)
        model.setRetention(60)
        precondition(model.clips.isEmpty)
        board.publish(.text("remove"))
        model.captureNow()
        model.removeClip(model.clips[0].id)
        precondition(model.clips.isEmpty)
        model.clearClips()
        precondition(board.value == .text("remove"))
        print("PASS · full-text search, PNG deduplication, favorites, exact retention boundary and write suppression")
    }

    private static func capacity() {
        let fixture = Fixture()
        let model = fixture.model, board = fixture.board
        model.start()
        defer { model.stop() }
        for i in 0...50 {
            board.publish(.text(String(i)))
            model.captureNow()
            if i == 0 { model.toggleFavorite(model.clips[0].id) }
        }
        precondition(model.clips.count == 50 && model.clips.last?.payload == .text("0"))
        precondition(!model.clips.contains { $0.payload == .text("1") })
        for record in model.clips where !record.favorite { model.toggleFavorite(record.id) }
        board.publish(.text("full"))
        model.captureNow()
        precondition(model.clips.count == 50 && model.clips.allSatisfy(\.favorite))
        model.clearClips()
        let text = String(repeating: "x", count: 256 * 1024)
        board.publish(.text(text + "x"))
        model.captureNow()
        precondition(model.clips.isEmpty)
        board.publish(.text(text))
        model.captureNow()
        precondition(model.clips.count == 1)
        // The mock bypasses native decoding. Pad a synthetic PNG to test byte budgets only.
        var data = TransferDemo.thumbnail()!
        data.append(Data(repeating: 0, count: 8 * 1024 * 1024 - data.count))
        board.publish(.png(data + Data([1])))
        model.captureNow()
        precondition(model.clips.count == 1)
        for n: UInt8 in [1, 2] {
            data[data.count - 1] = n
            board.publish(.png(data))
            model.captureNow()
        }
        precondition(model.clips.count == 2 && model.clips.reduce(0) { $0 + TransferPolicy.size($1.payload) } == 16 * 1024 * 1024)
        precondition((try? TransferBoard.checkSize(width: 4000, height: 2000)) != nil)
        precondition((try? TransferBoard.checkSize(width: 4001, height: 2000)) == nil)
        precondition((try? TransferBoard.checkSize(width: 8193, height: 1)) == nil)
        print("PASS · 50 records, 256 KiB text, 8 MiB PNG, 16 MiB total, pixel and edge limits")
    }

    private static func shelf(_ root: URL) throws {
        let fixture = Fixture()
        let model = fixture.model, board = fixture.board
        let manager = FileManager.default
        let folder = root.appendingPathComponent("folder", isDirectory: true)
        let file = root.appendingPathComponent("sample.txt")
        let moved = root.appendingPathComponent("original.txt")
        let link = root.appendingPathComponent("link")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("original".utf8).write(to: file)
        try manager.createSymbolicLink(at: link, withDestinationURL: file)
        model.start()
        defer { model.stop() }
        model.addFiles([file, folder, file, link, URL(string: "https://example.invalid")!,
                        URL(string: "file://remote.invalid/file.txt")!, moved])
        precondition(model.files.count == 2 && model.files[1].isDirectory && model.files.allSatisfy(\.available))
        let ids = model.files.map(\.id)
        model.setMonitoring(true)
        model.copyFiles(ids + ids)
        model.poll()
        precondition(board.references.map(\.path) == [file.path, folder.path] && board.captures == 0)
        precondition(model.dragURLs(ids).map(\.path) == [file.path, folder.path])
        model.revealFile(ids[0])
        precondition(fixture.revealed == [file])
        try manager.moveItem(at: file, to: moved)
        model.refreshFiles()
        precondition(!model.files[0].available)
        try Data("replacement".utf8).write(to: file)
        precondition(model.dragURLs(ids).isEmpty && !model.status.isEmpty)
        model.copyFiles(ids)
        precondition(board.references.map(\.path) == [folder.path])
        let writes = board.writes
        model.copyFiles([ids[0]])
        model.revealFile(ids[0])
        precondition(fixture.revealed.count == 1 && board.writes == writes)
        model.addFiles([file])
        precondition(model.files.count == 2 && model.files[0].id != ids[0])
        let replacement = model.files[0].id
        precondition(model.dragURLs(ids).isEmpty && model.dragURLs([replacement]) == [file])
        model.copyFiles([replacement])
        precondition(board.references == [file])
        model.removeFile(replacement)
        model.clearFiles()
        let original = try Data(contentsOf: moved), newValue = try Data(contentsOf: file)
        precondition(original == Data("original".utf8) && newValue == Data("replacement".utf8))
        precondition(manager.fileExists(atPath: folder.path) && model.files.isEmpty)
        let many = (0...64).map { root.appendingPathComponent("test-\($0)") }
        for item in many { try Data().write(to: item) }
        model.addFiles(many)
        precondition(model.files.count == 64)
        let oldID = model.files[0].id
        try manager.moveItem(at: many[0], to: root.appendingPathComponent("moved-test"))
        try Data().write(to: many[0])
        model.addFiles([many[0]])
        precondition(model.files.count == 64 && model.files[0].id != oldID && model.files[0].available)
        print("PASS · files, folders, metadata, stale same-path replacement, drag refusal, partial copy and preserved originals")
    }

    private static func isolation(_ root: URL) throws {
        let fixture = Fixture()
        let model = fixture.model, board = fixture.board
        model.setDemo(true)
        model.start()
        precondition(model.files.count >= 4 && model.clips.count >= 4 && board.touches == 0)
        model.setDemo(false)
        precondition(model.files.isEmpty && model.clips.isEmpty)
        model.addFiles([root])
        let fileID = model.files[0].id
        model.excludeApp("org.test.Hidden")
        model.setRetention(15)
        model.setMonitoring(true)
        board.publish(.text("older"))
        model.poll()
        fixture.date.addTimeInterval(300)
        board.publish(.text("newer"))
        model.poll()
        let recent = model.clips[0].id
        model.toggleFavorite(recent)
        let touches = board.touches, lookups = fixture.lookups
        model.setDemo(true)
        precondition(!model.monitoring && model.excludedApps.isEmpty)
        precondition(model.matches("newer", favoritesOnly: false).isEmpty && !model.files.contains { $0.id == fileID })
        model.setMonitoring(true)
        model.captureNow()
        model.copyClip(recent)
        model.copyClip(model.clips[0].id)
        model.copyFiles([fileID])
        model.copyFiles(model.files.map(\.id))
        model.revealFile(model.files[0].id)
        precondition(model.dragURLs(model.files.map(\.id)).isEmpty && model.dragURLs([fileID]).isEmpty)
        model.refreshFiles()
        model.clearFiles()
        model.clearClips()
        model.addFiles([root])
        model.setRetention(1440)
        model.excludeApp("demo.example")
        precondition(board.touches == touches && fixture.revealed.isEmpty && fixture.lookups == lookups)
        board.publish(.text("during demo"))
        fixture.date.addTimeInterval(600)
        model.expire()
        model.setDemo(false)
        precondition(model.retentionMinutes == 15 && model.excludedApps == ["org.test.hidden"])
        precondition(model.clips.count == 1 && model.clips[0].id == recent && model.clips[0].favorite)
        precondition(model.files.count == 1 && model.files[0].id == fileID && model.files[0].available)
        precondition(!model.monitoring && board.touches == touches)
        model.setMonitoring(true)
        model.poll()
        precondition(model.clips.count == 1 && model.clips[0].id == recent)
        model.setDemo(true)
        model.stop()
        model.setDemo(false)
        model.start()
        precondition(!model.isDemo && model.clips.isEmpty && model.files.isEmpty && !model.monitoring)
        precondition(model.excludedApps.isEmpty && model.retentionMinutes == 60)
        model.stop()
        print("PASS · demo isolation and restoration, hidden expiration, settings, no backfill, full stop cleanup")
    }
}
