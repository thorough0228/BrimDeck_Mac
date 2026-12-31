import Foundation

@MainActor final class FakeAudio: QueuePlayer {
    var duration = 20.0
    var position = 0.0
    var isPlaying = false
    var measurement: Double? = 0
    var loads = 0
    var volume = 1.0
    func spectrum() -> [Double] { [0.1, 0.5, 1] }

    func load(_ url: URL) throws {
        if url.lastPathComponent == "bad.wav" { throw PlayerFailure.unavailable }
        loads += 1
        position = 0
    }
    func play() -> Bool { isPlaying = true; return true }
    func pause() { isPlaying = false }
    func stop() { isPlaying = false; position = 0 }
    func seek(_ seconds: Double) { position = seconds }
    func level() -> Double? { measurement }
}

@MainActor final class FakeTap: ProcessMeter {
    var target: pid_t?
    var deny = false
    func spectrum() -> [Double] { target == nil ? [] : [0, 0.8, 1] }
    func start(pid: pid_t) throws {
        if deny { throw PlayerFailure.denied }
        target = pid
    }
    func stop() { target = nil }
    func level() -> Double? { target == nil ? nil : 0.25 }
}

actor FakeRemote: PlayerRemote {
    var commands: [PlayerCommand] = []
    var fail: PlayerFailure?
    var empty = false
    var delayed = false
    var pending: CheckedContinuation<Void, Never>?
    var playing = true
    func configure(fail: PlayerFailure? = nil, empty: Bool = false, delayed: Bool = false) {
        self.fail = fail
        self.empty = empty
        self.delayed = delayed
    }
    func releaseCancelled() async throws {
        precondition(pending != nil)
        pending?.resume()
        for _ in 0..<200 {
            if pending == nil { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw PlayerFailure.timeout
    }
    func waitForRequest() async throws {
        for _ in 0..<200 {
            if pending != nil { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw PlayerFailure.timeout
    }
    nonisolated func runningPID(_ source: MediaSource) -> pid_t? { source == .music ? 100 : 200 }
    func perform(_ command: PlayerCommand, source: MediaSource, pid: pid_t?) async throws -> PlayerSnapshot {
        commands.append(command)
        if let fail { throw fail }
        if delayed {
            await withCheckedContinuation { pending = $0 }
            precondition(Task.isCancelled, "superseded player request not cancelled")
            pending = nil
        }
        let id = runningPID(source)!
        if empty { return PlayerSnapshot(pid: id) }
        if command == .toggle { playing.toggle() }
        var time = 1.0
        if case .seek(let target) = command { time = target }
        let name = command == .next ? "下一站" : source.title
        return PlayerSnapshot(pid: id, trackID: name, title: name, duration: 90, position: time,
                              playing: playing, seekable: true)
    }
}

// Exercise the actual routing and menu decoder without looking up a running process.
private actor FakeMenu {
    var commands: [PlayerCommand] = []
    func perform(_ command: PlayerCommand, pid: pid_t) throws -> PlayerSnapshot {
        precondition(pid == 301)
        commands.append(command)
        let labels: [String]
        switch command {
        case .read: labels = ["播放/暂停"]
        case .toggle: labels = ["暂停", "上一首", "下一首"]
        case .next: labels = ["Play", "Previous Track", "Next Track"]
        case .previous: labels = ["上一个", "下一个"]
        case .seek, .cycleMode, .volumeUp, .volumeDown: preconditionFailure("unsupported control")
        }
        let items = labels.map { NeteasePlayer.Controls.Item(name: $0, enabled: true) }
        return try NeteasePlayer.Controls(items: items).snapshot(pid: pid)
    }
}

@main @MainActor
struct MediaChecks {
    static func main() async throws {
        let root = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        if CommandLine.arguments.dropFirst().first == "--silent-local" {
            try await checkSilentLocal(root)
            return
        }
        let errors = MediaModel.selfTest() + NativeAudioChecks.checkNeteaseControls()
        precondition(errors.isEmpty, errors.joined(separator: ", "))
        try checkLyrics(root)
        try await checkProtocol()
        try await checkLocal(root)
        try await checkRemote(root)
        try await checkNetease()
        try await checkLibrary(root)
        try await checkWindow(root)
        try await checkSessions(root)
        print("PASS · offline media model, no player, audio or permissions used")
    }

    static func waitUntil(_ predicate: @MainActor () -> Bool) async throws {
        for _ in 0..<300 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw PlayerFailure.timeout
    }

    static func checkLyrics(_ root: URL) throws {
        let early = try LyricSheet("[00:03.00]提前\r\n[offset:+500]")
        let late = try LyricSheet("[offset:-500]\n[00:03.00]延迟")
        precondition(early.index(at: 2.499) == nil && early.index(at: 2.5) == 0)
        precondition(late.index(at: 3.499) == nil && late.index(at: 3.5) == 0)
        let value = try LyricSheet("[ti:短句]\n[00:15.25][00:01.010]纸船\n[00:05.3]划过小桥\n[00:10.00]")
        precondition(value.lines == ["纸船", "划过小桥", "", "纸船"])
        precondition(value.index(at: 1.009) == nil && value.index(at: 1.01) == 0)
        precondition(value.index(at: 5.3) == 1 && value.index(at: 11) == nil)
        precondition(value.index(at: 15.25) == 3 && value.index(at: 2) == 0)
        precondition(value.index(at: .infinity) == nil && value.index(at: -.infinity) == nil)
        let txt = root.appendingPathComponent("plain.txt")
        try Data([0xd6, 0xd0, 0xce, 0xc4]).write(to: txt)
        let gb = try LyricSheet.read(txt)
        precondition(!gb.timed && gb.lines == ["中文"] && gb.index(at: 3) == nil)
        try "窗台\n晨光".data(using: .utf16)!.write(to: txt)
        let utf = try LyricSheet.read(txt)
        precondition(utf.lines == ["窗台", "晨光"])
        for input in ["", "[00:65]异常", "[offset:bad]\n文字", "入\0口", String(repeating: "a", count: 4097)] {
            precondition((try? LyricSheet(input)) == nil)
        }
        try Data(repeating: 65, count: 262145).write(to: txt)
        precondition((try? LyricSheet.read(txt)) == nil)
        let other = root.appendingPathComponent("link.lrc")
        try FileManager.default.createSymbolicLink(at: other, withDestinationURL: txt)
        precondition((try? LyricSheet.read(other)) == nil)
        precondition((try? LyricSheet.read(URL(string: "https://example.invalid/test.lrc")!)) == nil)
        print("PASS · LRC ±500 ms, multi-stamp, blank lines, reverse lookup, UTF-16/GB, invalid input")
    }

    static func checkProtocol() async throws {
        let fields = ["ok", "true", "120000", "15,25", "123", "晨光", "示例", "小窗", "shuffle", "yes"]
        let response = Data(fields.joined(separator: "\u{1f}").utf8)
        let decoded = try PlayerAutomation.decode(response, source: .spotify, pid: 3)
        precondition(decoded.playbackMode == "随机播放" && decoded.canChangeMode && decoded.canAdjustVolume)
        precondition(decoded.duration == 120 && decoded.position == 15.25 && decoded.playing && decoded.seekable)
        let music = try PlayerAutomation.decode(response, source: .music, pid: 5)
        precondition(music.duration == 120000 && music.artist == "示例" && music.album == "小窗")
        for (raw, failure) in [("error:-600", PlayerFailure.closed), ("error:-1743", .denied),
                               ("error:-1712", .timeout), ("bad", .unavailable)] {
            do {
                _ = try PlayerAutomation.decode(Data(raw.utf8), source: .music, pid: 9)
                preconditionFailure("expected failure")
            } catch let error as PlayerFailure { precondition(error == failure) }
        }
        for source in [MediaSource.music, .spotify] {
            for command in [PlayerCommand.read, .next, .previous, .toggle, .seek(1.23), .volumeUp, .volumeDown, .cycleMode] {
                let script = try PlayerAutomation.script(source, command)
                precondition(script.contains("is not running") && script.contains(source.bundleID!))
            }
        }
        precondition((try? PlayerAutomation.script(.music, .seek(.nan))) == nil)
        // Exercise the subprocess timeout with a harmless fixed system utility, never osascript.
        try await Task.detached {
            let output = try PlayerAutomation.run(URL(fileURLWithPath: "/usr/bin/printf"), ["ok"], timeout: 2)
            precondition(output == Data("ok".utf8))
            do {
                _ = try PlayerAutomation.run(URL(fileURLWithPath: "/bin/sleep"), ["3"], timeout: 0.15)
                preconditionFailure("expected timeout")
            } catch PlayerFailure.timeout {}
        }.value
        print("PASS · isolated automation protocol, Spotify units, script templates, helper timeout")
    }

    static func checkLocal(_ root: URL) async throws {
        let player = FakeAudio()
        let model = MediaModel(local: player, tap: FakeTap(), remote: FakeRemote())
        defer { model.stop() }
        model.setVisible(true)
        let tracks = ["one.wav", "two.wav"].map { root.appendingPathComponent($0) }
        model.loadFiles(tracks)
        precondition(model.title == "one" && model.isPlaying && model.canSkip && model.canSeek)
        precondition(model.canToggle && model.playbackKnown)
        model.advance()
        precondition(model.levelHistory.last == 0)
        player.measurement = nil
        model.advance()
        precondition(model.levelHistory.isEmpty)
        player.measurement = 0.4
        for _ in 0..<50 { model.advance() }
        precondition(model.levelHistory.count == 40 && model.levelHistory.last == 0.4)
        model.setVisible(false)
        precondition(model.levelHistory.isEmpty && player.isPlaying)
        precondition(model.clockInterval == 10000)
        model.seek(19.75)
        precondition(model.clockInterval == 250)
        model.seek(0)
        print("PASS · hidden 20 s track, 10000 ms interval, 250 ms near EOF")
        model.setVisible(true)
        let url = root.appendingPathComponent("timed.lrc")
        try Data("[00:00.50]露水\n[00:03.00]晨风".utf8).write(to: url)
        model.importLyrics(url)
        try await waitUntil { model.lyricsTimed }
        model.togglePlayback()
        precondition(model.clockInterval == nil)
        model.seek(5)
        precondition(model.lyricIndex == 1 && !model.isPlaying)
        model.seek(1)
        precondition(model.lyricIndex == 0)
        model.seek(.nan)
        precondition(model.position == 1)
        model.seek(-1)
        precondition(model.position == 0 && model.lyricIndex == nil)
        model.next()
        precondition(!model.isPlaying && model.title == "two" && model.lyrics.isEmpty)
        model.previous()
        model.togglePlayback()
        player.position = player.duration
        player.isPlaying = false
        model.advance()
        precondition(model.title == "two" && model.isPlaying)
        player.position = player.duration
        player.isPlaying = false
        model.advance()
        precondition(!model.isPlaying && model.position == model.duration)
        model.loadFiles([root.appendingPathComponent("bad.wav")])
        precondition(model.source == nil && !model.status.isEmpty)
        print("PASS · mock local queue, paused skip, EOF, seek, lyric clearing, silence vs unavailable")
    }

    static func checkRemote(_ root: URL) async throws {
        let remote = FakeRemote(), tap = FakeTap(), audio = FakeAudio()
        let model = MediaModel(local: audio, tap: tap, remote: remote)
        defer { model.stop() }
        model.setVisible(true)
        for failure in [PlayerFailure.closed, .denied, .timeout, .unavailable] {
            await remote.configure(fail: failure)
            model.connect(.music)
            try await waitUntil { !model.busy }
            precondition(model.source == nil && model.status == failure.message(.music))
        }
        await remote.configure(empty: true)
        model.connect(.music)
        try await waitUntil { !model.busy }
        precondition(model.title.isEmpty && !model.canSeek && !model.canSkip && !model.canToggle)
        await remote.configure(delayed: true)
        model.connect(.music)
        try await remote.waitForRequest()
        await remote.configure()
        model.connect(.spotify)
        try await waitUntil { !model.busy }
        try await remote.releaseCancelled()
        precondition(model.source == .spotify && model.title == "Spotify" && !model.levelsEnabled && tap.target == nil)
        tap.deny = true
        model.setLevelsEnabled(true)
        precondition(!model.levelsEnabled && model.levelStatus.contains("失败"))
        tap.deny = false
        model.setLevelsEnabled(true)
        model.advance()
        precondition(tap.target == 200 && model.levelHistory.last == 0.25)
        model.setVisible(false)
        precondition(tap.target == nil && model.levelHistory.isEmpty)
        precondition(model.clockInterval == 15000)
        model.setVisible(true)
        model.seek(12)
        try await waitUntil { !model.busy }
        precondition(model.position >= 12 && model.position < 13)
        model.importLyrics(root.appendingPathComponent("timed.lrc"))
        try await waitUntil { model.lyricsTimed }
        model.next()
        try await waitUntil { !model.busy }
        precondition(model.title == "下一站" && model.lyrics.isEmpty)
        model.togglePlayback()
        try await waitUntil { !model.busy }
        precondition(!model.isPlaying && tap.target == nil)
        precondition(model.clockInterval == 2000)
        let count = await remote.commands.count
        model.setDemo(true)
        model.connect(.music)
        model.loadFiles([root.appendingPathComponent("unused.wav")])
        model.next()
        model.seek(10)
        model.togglePlayback()
        let after = await remote.commands.count
        precondition(model.isDemo && count == after && audio.loads == 0 && tap.target == nil)
        model.setDemo(false)
        precondition(model.source == nil && model.lyrics.isEmpty && model.levelHistory.isEmpty)
        precondition(model.clockInterval == nil)
        print("PASS · mock controls, permission failures, stale reply rejection, PID meter lifecycle, demo isolation")
    }

    static func checkNetease() async throws {
        precondition(MediaSource.netease.bundleID == "com.netease.163music" && MediaSource.netease.title == "网易云音乐")
        for command in [PlayerCommand.read, .toggle, .previous, .next, .seek(2), .cycleMode, .volumeUp, .volumeDown] {
            precondition((try? PlayerAutomation.script(.netease, command)) == nil)
        }
        precondition((try? PlayerAutomation.decode(Data("empty".utf8), source: .netease, pid: 301)) == nil)
        let menu = FakeMenu()
        let remote = PlayerAutomation(lookup: { $0 == .netease ? 301 : nil },
                                      menuCommand: { try await menu.perform($0, pid: $1) })
        do {
            _ = try await remote.perform(.read, source: .netease, pid: 302)
            preconditionFailure("changed process")
        } catch PlayerFailure.closed {}
        do {
            _ = try await remote.perform(.seek(-1), source: .netease, pid: 301)
            preconditionFailure("unsupported seek")
        } catch PlayerFailure.unsupported {}
        let wrong = PlayerAutomation(lookup: { _ in 301 }, menuCommand: { _, _ in PlayerSnapshot(pid: 302) })
        do {
            _ = try await wrong.perform(.read, source: .netease, pid: nil)
            preconditionFailure("mismatched reply")
        } catch PlayerFailure.closed {}
        let tap = FakeTap()
        let model = MediaModel(local: FakeAudio(), tap: tap, remote: remote)
        defer { model.stop() }
        model.setVisible(true)
        model.connect(.netease)
        try await waitUntil { !model.busy }
        precondition(model.source == .netease && model.title.isEmpty && model.status.isEmpty)
        precondition(!model.playbackKnown && !model.isPlaying && model.canToggle && !model.canSkip)
        precondition(model.position == -1 && model.duration == 0 && !model.canSeek)
        model.next()
        model.seek(2)
        model.togglePlayback()
        try await waitUntil { !model.busy }
        precondition(model.isPlaying && model.playbackKnown && model.canSkip && model.canToggle)
        model.setLevelsEnabled(true)
        model.advance()
        precondition(model.levelsEnabled && model.levelHistory == [0.25] && tap.target == 301)
        precondition(model.spectrum == [0, 0.8, 1] && model.clockInterval == 100)
        model.setLevelsEnabled(false)
        precondition(model.spectrum.isEmpty && tap.target == nil)
        precondition(model.clockInterval == 2000 && model.position == -1)
        model.next()
        try await waitUntil { !model.busy }
        precondition(!model.isPlaying && model.playbackKnown && model.canSkip)
        model.previous()
        try await waitUntil { !model.busy }
        precondition(!model.canToggle && !model.playbackKnown && model.canSkip)
        model.togglePlayback()
        model.setVisible(false)
        precondition(model.clockInterval == nil && !model.canSkip && !model.canToggle)
        model.setVisible(true)
        try await waitUntil { model.canToggle }
        let commands = await menu.commands
        precondition(commands == [.read, .toggle, .next, .previous, .read])
        model.disconnect()
        precondition(model.clockInterval == nil && !model.playbackKnown && !model.canToggle && !model.canSkip)

        let mock = FakeRemote()
        let other = MediaModel(local: FakeAudio(), tap: tap, remote: mock)
        defer { other.stop() }
        other.setVisible(true)
        for failure in [PlayerFailure.closed, .accessibilityDenied, .neteaseUnavailable, .timeout] {
            await mock.configure(fail: failure)
            other.connect(.netease)
            try await waitUntil { !other.busy }
            precondition(other.source == nil && other.status == failure.message(.netease))
        }
        await mock.configure(delayed: true)
        other.connect(.netease)
        try await mock.waitForRequest()
        await mock.configure()
        other.connect(.music)
        try await waitUntil { !other.busy }
        try await mock.releaseCancelled()
        precondition(other.source == .music && other.title == "音乐" && other.canSeek)
        other.setLevelsEnabled(true)
        precondition(tap.target == 100)
        other.connect(.netease)
        try await waitUntil { !other.busy }
        precondition(other.canSeek && !other.levelsEnabled && tap.target == nil)
        precondition(other.title == "网易云音乐" && other.duration == 90 && other.position >= 1)
        await mock.configure(fail: .unsupported)
        other.togglePlayback()
        try await waitUntil { !other.busy }
        precondition(other.source == .netease && !other.canToggle && !other.playbackKnown)
        await mock.configure()
        other.setVisible(false)
        other.setVisible(true)
        try await waitUntil { other.canToggle }
        precondition(other.status.isEmpty)
        await mock.configure(fail: .closed)
        other.togglePlayback()
        try await waitUntil { !other.busy }
        precondition(other.source == nil && !other.isPlaying && !other.playbackKnown && other.title.isEmpty)
        await mock.configure(delayed: true)
        other.connect(.netease)
        try await mock.waitForRequest()
        other.setVisible(false)
        try await mock.releaseCancelled()
        precondition(other.source == nil && !other.busy && other.clockInterval == nil)
        other.setVisible(true)
        other.connect(.netease)
        try await mock.waitForRequest()
        other.stop()
        try await mock.releaseCancelled()
        precondition(other.source == nil && !other.canToggle && other.clockInterval == nil)
        print("PASS · NetEase menu routing, capabilities, unknown state, opt-in meter, PID, failures and late replies")
    }
}
