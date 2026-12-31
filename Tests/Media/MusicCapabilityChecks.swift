import Foundation

@MainActor private final class FakeReader: MusicWindowReading {
    var update: (@MainActor (String, String, String, Data?, Double?) -> Void)?
    var finish: (@MainActor (String) -> Void)?
    var starts = 0
    var stops = 0

    func start(pid: pid_t, onUpdate: @escaping @MainActor (String, String, String, Data?, Double?) -> Void,
               onStop: @escaping @MainActor (String) -> Void) {
        precondition(pid == 401)
        starts += 1
        update = onUpdate
        finish = onStop
    }

    func stop() { stops += 1 }
}

private actor MenuSession: PlayerRemote {
    var commands: [PlayerCommand] = []
    var mode = "顺序播放"
    var failure: PlayerFailure?

    func reject(_ error: PlayerFailure?) { failure = error }
    nonisolated func runningPID(_ source: MediaSource) -> pid_t? { source == .netease ? 401 : 402 }
    func perform(_ command: PlayerCommand, source: MediaSource, pid: pid_t?) async throws -> PlayerSnapshot {
        commands.append(command)
        if let failure { throw failure }
        if command == .cycleMode { mode = "随机播放" }
        return PlayerSnapshot(pid: runningPID(source)!, position: -1, playing: true, playbackMode: mode,
                              canChangeMode: true, canAdjustVolume: true)
    }
}

extension MediaChecks {
    static func checkLibrary(_ root: URL) async throws {
        let player = FakeAudio()
        var written: [String] = []
        let favorites = MusicFavorites(load: { written }, save: { written = $0 })
        let model = MediaModel(local: player, tap: FakeTap(), remote: FakeRemote(), metadata: { url in
            let first = url.lastPathComponent == "a.wav"
            if first { try? await Task.sleep(for: .milliseconds(100)) }
            return (first ? "甲" : "乙", "合成作者", "合成专辑", Data([first ? 1 : 2]))
        }, favorites: favorites)
        defer { model.stop() }
        model.setVisible(true)
        let files = ["a.wav", "b.wav"].map { root.appendingPathComponent($0) }
        model.loadFiles(files)
        precondition(model.canAdjustVolume && model.canChangeMode && model.playbackMode == "顺序播放")
        model.setLocalVolume(0.35)
        model.adjustVolume(up: true)
        precondition(abs(player.volume - 0.4) < 0.001)
        model.setLocalVolume(.nan)
        precondition(model.localVolume == player.volume)
        model.setLocalVolume(-3)
        precondition(player.volume == 0)
        model.adjustVolume(up: true)
        model.toggleFavorite()
        precondition(model.isFavorite && written.count == 1 && written[0].count == 64)
        precondition(written[0].allSatisfy(\.isHexDigit))
        model.next()
        try await waitUntil { model.title == "乙" }
        precondition(model.artist == "合成作者" && model.album == "合成专辑" && model.artworkData == Data([2]))
        precondition(!model.isFavorite && player.volume == 0.05)
        model.advance()
        precondition(model.spectrum == [0.1, 0.5, 1])
        model.cycleMode()
        precondition(model.playbackMode == "列表循环")
        player.position = player.duration
        player.isPlaying = false
        model.advance()
        precondition(model.title == "a" && model.isPlaying && model.isFavorite && model.artworkData == nil)
        model.toggleFavorite()
        precondition(written.isEmpty && !model.isFavorite)
        model.importLyrics(root.appendingPathComponent("timed.lrc"))
        try await waitUntil { model.lyricsTimed }
        model.seekToLyric(1)
        precondition(player.position == 3 && model.lyricIndex == 1)
        model.seekToLyric(-1)
        model.seekToLyric(Int.max)
        precondition(player.position == 3)
        model.cycleMode()
        precondition(model.playbackMode == "单曲循环")
        player.position = player.duration
        player.isPlaying = false
        model.advance()
        precondition(model.position == 0 && model.isPlaying && !model.lyrics.isEmpty)
        model.cycleMode()
        precondition(model.playbackMode == "随机播放")
        model.next()
        try await waitUntil { model.title == "乙" }
        model.previous()
        try await waitUntil { model.title == "甲" }
        precondition(model.artworkData == Data([1]) && model.lyrics.isEmpty)
        model.cycleMode()
        precondition(model.playbackMode == "顺序播放")
        model.stop()
        precondition(model.artworkData == nil && !model.canFavorite && model.playbackMode == nil && model.spectrum.isEmpty)
        print("PASS · asynchronous tags, private favorites, player volume, four queue modes, cue seek and spectrum")
    }

    static func checkWindow(_ root: URL) async throws {
        let path = root.appendingPathComponent("window.lrc")
        let lines = "[00:00]甲\n[00:30]乙"
        for length in ["", "[length:00:00]", "[length:00:30:05]", "[length:00:60]",
                       "[length:00:20]", "[length:02:00][length:03:00]", "[length:01:00.1234]"] {
            let sheet = try LyricSheet(length + "\n" + lines)
            precondition(sheet.durationHint == nil)
        }
        let reader = FakeReader(), menu = MenuSession(), tap = FakeTap()
        var now = 100.0
        let model = MediaModel(local: FakeAudio(), tap: tap, remote: menu, windowReader: reader, clock: { now })
        defer { model.stop() }
        model.setNeteaseWindowReading(true)
        precondition(reader.starts == 0)
        model.setVisible(true)
        model.connect(.netease)
        try await waitUntil { !model.busy }
        precondition(model.canReadNeteaseWindow && !model.readingNeteaseWindow && reader.starts == 0)
        model.setNeteaseWindowReading(true)
        model.setNeteaseWindowReading(true)
        precondition(reader.starts == 1 && tap.target == nil && !model.levelsEnabled)
        let send = reader.update!
        let oldStop = reader.finish!
        send("合成标题", "甲", "专辑", Data([1]), 0.5)
        try Data(lines.utf8).write(to: path)
        model.importLyrics(path)
        try await waitUntil { model.lyrics.count == 2 }
        precondition(model.lyricIndex == nil && !model.lyricsTimed && model.estimatedLyricTime == nil)
        try Data(("[length:01:00.50]\n" + lines).utf8).write(to: path)
        model.importLyrics(path)
        try await waitUntil { model.lyricsTimed }
        precondition(model.estimatedLyricTime == 30.25 && model.lyricDurationHint == 60.5 && model.lyricIndex == 1)
        precondition(model.position == -1 && model.duration == 0 && !model.canSeek)
        model.seekToLyric(0)
        send("合成标题", "甲", "专辑", Data([1]), 0)
        precondition(model.lyricIndex == 0 && model.estimatedLyricTime == 0)
        for invalid: Double? in [nil, -.infinity, .nan, -0.1, 1.1] {
            send("合成标题", "甲", "专辑", Data([1]), invalid)
            precondition(model.neteaseProgress == nil && model.estimatedLyricTime == nil && model.lyricIndex == nil)
        }
        send("合成标题", "甲", "专辑", Data([1]), 1)
        model.cycleMode()
        try await waitUntil { !model.busy }
        precondition(model.playbackMode == "随机播放")
        model.adjustVolume(up: true)
        try await waitUntil { !model.busy }
        model.adjustVolume(up: false)
        try await waitUntil { !model.busy }
        for _ in 0..<100 {
            if await menu.commands.count >= 5 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let commands = await menu.commands
        precondition(commands == [.read, .cycleMode, .volumeUp, .volumeDown, .read])
        precondition(model.title == "合成标题" && model.album == "专辑" && model.artworkData == Data([1]) && model.lyricIndex == 1)
        model.next()
        precondition(model.artworkData == nil && model.title.isEmpty && model.lyrics.isEmpty)
        send("合成标题", "甲", "专辑", Data([1]), 0.9)
        precondition(model.title.isEmpty && model.estimatedLyricTime == nil)
        send("合成标题", "乙", "专辑", Data([2]), 0.2)
        try await waitUntil { !model.busy }
        send("合成标题", "甲", "专辑", Data([1]), 0.9)
        precondition(model.artist == "乙" && model.artworkData == Data([2]))
        now += 2.1
        send("合成标题", "甲", "专辑", Data([1]), 0.1)
        precondition(model.artist == "甲" && model.neteaseProgress == 0.1)
        await menu.reject(.unsupported)
        model.previous()
        try await waitUntil { !model.busy }
        send("合成标题", "甲", "专辑", Data([1]), 0.2)
        precondition(model.artist == "甲" && model.neteaseProgress == 0.2)
        await menu.reject(nil)
        model.advance()
        try await waitUntil { model.canToggle }
        model.setLevelsEnabled(true)
        model.setNeteaseWindowReading(false)
        precondition(tap.target == 401 && reader.stops == 1 && model.title.isEmpty && model.neteaseProgress == nil)
        model.setNeteaseWindowReading(true)
        send("旧请求", "甲", "专辑", nil, 0.1)
        oldStop("迟到错误")
        precondition(model.title.isEmpty && model.readingNeteaseWindow && model.status.isEmpty)
        reader.update?("新请求", "乙", "专辑", Data([3]), 0.6)
        reader.finish?("用户取消")
        precondition(model.source == .netease && model.canToggle && !model.readingNeteaseWindow)
        precondition(model.artworkData == nil && model.title.isEmpty && model.neteaseProgress == nil)
        model.setNeteaseWindowReading(true)
        model.setVisible(false)
        reader.update?("已隐藏", "乙", "专辑", Data([4]), 0.25)
        precondition(!model.canReadNeteaseWindow && !model.readingNeteaseWindow && model.title.isEmpty)
        precondition(tap.target == nil && model.clockInterval == nil)
        model.setVisible(true)
        try await waitUntil { model.canReadNeteaseWindow }
        precondition(!model.readingNeteaseWindow)
        model.setNeteaseWindowReading(true)
        model.connect(.spotify)
        reader.update?("已切源", "甲", "专辑", nil, 1)
        try await waitUntil { !model.busy }
        precondition(model.source == .spotify && !model.readingNeteaseWindow && model.title.isEmpty)
        print("PASS · isolated mini-window, consent, stale frames, static lyrics, explicit duration, estimated cues, menu confirmation")
    }
}

private actor SeekPlayer: PlayerRemote {
    var time = 1.0
    var reject = false
    var id = "track1"
    var reads = 0
    nonisolated func runningPID(_ source: MediaSource) -> pid_t? { 503 }
    func configure(time: Double, reject: Bool = false) { self.time = time; self.reject = reject }
    func perform(_ command: PlayerCommand, source: MediaSource, pid: pid_t?) async throws -> PlayerSnapshot {
        if command == .read { reads += 1 }
        if reject, case .seek = command { throw PlayerFailure.unsupported }
        if command == .next { id = "track2" }
        if command == .previous { id = "track1" }
        return PlayerSnapshot(pid: 503, trackID: id, title: "同名", artist: "同一歌手",
                              duration: 100, position: time, playing: false, seekable: true)
    }
}

extension MediaChecks {
    static func checkSessions(_ root: URL) async throws {
        let lrc = root.appendingPathComponent("timed.lrc")
        let sheet = try LyricSheet.read(lrc)
        var cache = SessionLyrics()
        let start = Date(timeIntervalSince1970: 100)
        for index in 0..<9 { cache.put(sheet, for: String(index), now: start) }
        let old = cache.lookup("0", now: start)
        let retained = cache.lookup("1", now: start.addingTimeInterval(1799))
        let expired = cache.lookup("1", now: start.addingTimeInterval(1800))
        precondition(old == nil && retained != nil && expired == nil && cache.nextExpiry == nil)
        let player = SeekPlayer()
        let model = MediaModel(local: FakeAudio(), tap: FakeTap(), remote: player)
        defer { model.stop() }
        model.setVisible(true)
        model.connect(.music)
        try await waitUntil { model.canSeek }
        model.importLyrics(lrc)
        try await waitUntil { model.lyricsTimed }
        model.seek(23)
        precondition(model.position == 23)
        try await waitUntil { !model.busy }
        precondition(model.position == 23 && model.lyricIndex == 1)
        await player.configure(time: 23.25)
        try await waitUntil { model.position == 23.25 }
        model.seek(40)
        try await waitUntil { !model.busy }
        precondition(model.position == 40)
        try await waitUntil { model.position == 23.25 }
        model.seek(61)
        try await waitUntil { !model.busy }
        model.next()
        try await waitUntil { !model.busy }
        precondition(model.lyrics.isEmpty && model.position == 23.25)
        model.previous()
        try await waitUntil { !model.busy }
        precondition(model.lyricsTimed && model.lyricIndex == 1)
        model.clearLyrics()
        model.next()
        try await waitUntil { !model.busy }
        model.previous()
        try await waitUntil { !model.busy }
        precondition(model.lyrics.isEmpty)
        await player.configure(time: 5, reject: true)
        model.seek(44)
        try await waitUntil { !model.busy }
        precondition(!model.canSeek && model.position == 23.25)
        await player.configure(time: 5)
        model.connect(.spotify)
        try await waitUntil { model.canSeek }
        model.seek(67)
        model.disconnect()
        precondition(model.position == 0 && model.lyrics.isEmpty && !model.canSeek)
        let a = root.appendingPathComponent("identity1.wav")
        let b = root.appendingPathComponent("identity2.wav")
        try Data([1]).write(to: a)
        try Data([2]).write(to: b)
        model.loadFiles([a, b])
        model.importLyrics(lrc)
        try await waitUntil { model.lyricsTimed }
        model.next()
        precondition(model.lyrics.isEmpty)
        model.previous()
        precondition(model.lyricsTimed)
        model.next()
        try Data([4, 5]).write(to: a, options: .atomic)
        model.previous()
        precondition(model.lyrics.isEmpty)
        model.importLyrics(lrc)
        try await waitUntil { model.lyricsTimed }
        model.disconnect()
        model.loadFiles([a])
        precondition(model.lyrics.isEmpty)

        let delayed = FakeRemote()
        let rival = MediaModel(local: FakeAudio(), tap: FakeTap(), remote: delayed)
        defer { rival.stop() }
        rival.setVisible(true)
        rival.connect(.music)
        try await waitUntil { rival.canSkip }
        await delayed.configure(delayed: true)
        rival.setVisible(false)
        rival.setVisible(true)
        try await delayed.waitForRequest()
        await delayed.configure()
        rival.next()
        try await waitUntil { rival.title == "下一站" }
        try await delayed.releaseCancelled()
        precondition(rival.title == "下一站")
        print("PASS · stale seek echo, fresh confirmation, rollback, identity-bound lyrics, replacement, clear, eviction and expiry")
    }
}
