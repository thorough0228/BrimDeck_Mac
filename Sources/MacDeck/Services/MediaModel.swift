import Foundation
import Combine

enum MediaSource: String, CaseIterable, Identifiable {
    case local, music, spotify
    var id: String { rawValue }
    var title: String {
        switch self {
        case .local: return "本地"
        case .music: return "音乐"
        case .spotify: return "Spotify"
        }
    }
}

@MainActor
final class MediaModel: ObservableObject {
    @Published private(set) var source: MediaSource?
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var album = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var position = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var canSeek = false
    @Published private(set) var canSkip = false
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    @Published private(set) var lyrics: [String] = []
    @Published private(set) var lyricIndex: Int?
    @Published private(set) var lyricsTimed = false
    @Published private(set) var levelHistory: [Double] = []
    @Published private(set) var levelsEnabled = false
    @Published private(set) var levelStatus = "未开启"
    @Published private(set) var isDemo = false

    private let local: QueuePlayer
    private let tap: ProcessMeter
    private let remote: PlayerRemote
    private var queue: [URL] = []
    private var current = 0
    private var sheet: LyricSheet?
    private var visible = false
    private var tapping = false
    private var pid: pid_t?
    private var trackID = ""
    private var seekRejected = false
    private var hasPosition = false
    private var clockTask: Task<Void, Never>?
    private var request: Task<Void, Never>?
    private var lyricTask: Task<Void, Never>?
    private var sampleTime = 0.0
    private var pollAfter = 0.0
    private var uptime: Double { ProcessInfo.processInfo.systemUptime }

    convenience init() {
        self.init(local: LocalAudioPlayer(), tap: PlayerLevelTap(), remote: PlayerAutomation())
    }

    init(local: QueuePlayer, tap: ProcessMeter, remote: PlayerRemote) {
        self.local = local
        self.tap = tap
        self.remote = remote
    }

    deinit {
        clockTask?.cancel()
        request?.cancel()
        lyricTask?.cancel()
    }

    func disconnect() {
        clockTask?.cancel()
        clockTask = nil
        request?.cancel()
        request = nil
        clearLyrics()
        stopMeter()
        if source == .local && !isDemo { local.stop() }
        queue.removeAll()
        current = 0
        pid = nil
        trackID = ""
        seekRejected = false
        hasPosition = false
        source = nil
        title = ""
        artist = ""
        album = ""
        status = ""
        position = 0
        duration = 0
        isPlaying = false
        busy = false
        canSeek = false
        canSkip = false
        levelsEnabled = false
        levelStatus = "未开启"
    }

    func stop() {
        disconnect()
        visible = false
        isDemo = false
    }

    func connect(_ source: MediaSource) {
        guard source != .local, !isDemo else { return }
        disconnect()
        self.source = source
        send(.read)
        scheduleClock()
    }

    private func send(_ command: PlayerCommand) {
        guard let source, source != .local, !isDemo, !busy else { return }
        if command == .read && request != nil { return }
        request?.cancel() // a control may supersede a background poll
        if pid == nil || command != .read { busy = true }
        request = Task { [weak self, remote, pid] in
            do {
                try Task.checkCancellation()
                let update = try await remote.perform(command, source: source, pid: pid)
                guard !Task.isCancelled, let self, self.source == source else { return }
                guard update.pid > 0, pid == nil || update.pid == pid else { throw PlayerFailure.closed }
                self.request = nil
                if self.busy { self.busy = false }
                self.apply(update, command: command)
            } catch {
                guard !Task.isCancelled, let self else { return }
                let failure = error as? PlayerFailure ?? .unavailable
                if failure == .unsupported, pid != nil, command != .read {
                    self.busy = false
                    self.request = nil
                    if case .seek = command {
                        self.seekRejected = true
                        self.canSeek = false
                    }
                } else {
                    self.disconnect()
                }
                self.status = failure.message(source)
            }
        }
    }

    private func apply(_ update: PlayerSnapshot, command: PlayerCommand) {
        let wasPlaying = isPlaying
        let changed = trackID != update.trackID || title != update.title ||
            artist != update.artist || album != update.album
        if changed || command == .next || command == .previous {
            clearLyrics()
            levelHistory.removeAll()
            seekRejected = false
        }
        pid = update.pid
        trackID = update.trackID
        if title != update.title { title = update.title }
        if artist != update.artist { artist = update.artist }
        if album != update.album { album = update.album }
        let playing = update.playing && !title.isEmpty
        if isPlaying != playing { isPlaying = playing }
        if canSkip != !title.isEmpty { canSkip = !title.isEmpty }
        if duration != update.duration { duration = update.duration }
        hasPosition = update.seekable
        let seekable = canSkip && update.seekable && duration > 0 && !seekRejected
        if canSeek != seekable { canSeek = seekable }
        setPosition(update.position)
        if title.isEmpty {
            if status != "请在播放器中选择曲目" { status = "请在播放器中选择曲目" }
        }
        else if changed || command != .read { status = "" }
        sampleTime = uptime
        pollAfter = sampleTime + (visible ? 2 : 15)
        updateMeter()
        if !visible || wasPlaying != isPlaying || !playing { scheduleClock() }
    }

    func loadFiles(_ urls: [URL]) {
        guard !isDemo, !urls.isEmpty else { return }
        guard urls.count <= 256, urls.allSatisfy({ $0.isFileURL && ($0.host ?? "").isEmpty }) else {
            status = "一次请选择最多 256 个本机音频文件"
            return
        }
        disconnect()
        source = .local
        queue = urls
        levelsEnabled = true
        loadLocal(0, autoplay: true)
    }

    private func loadLocal(_ index: Int, autoplay: Bool) {
        clearLyrics()
        stopMeter()
        local.stop()
        do {
            try local.load(queue[index])
            guard local.duration.isFinite, local.duration > 0 else { throw PlayerFailure.unavailable }
        } catch {
            disconnect()
            status = "无法打开音频，请检查文件和格式后重新选择"
            return
        }
        current = index
        title = queue[index].deletingPathExtension().lastPathComponent
        duration = local.duration
        setPosition(0)
        canSeek = true
        canSkip = queue.count > 1
        isPlaying = autoplay && local.play()
        status = autoplay && !isPlaying ? "无法播放，请检查输出设备" : ""
        sampleTime = uptime
        updateMeter()
        scheduleClock()
    }

    func togglePlayback() {
        guard !title.isEmpty, !busy else { return }
        if isDemo {
            isPlaying.toggle()
            if isPlaying && position >= duration { setPosition(0) }
        } else if source == .local {
            if isPlaying {
                local.pause()
                setPosition(local.position)
                isPlaying = false
            } else {
                if position >= duration { local.seek(0); setPosition(0) }
                isPlaying = local.play()
                status = isPlaying ? "" : "无法播放，请检查输出设备"
            }
        } else {
            send(.toggle)
            return
        }
        sampleTime = uptime
        updateMeter()
        scheduleClock()
    }

    func previous() { skip(-1) }
    func next() { skip(1) }
    private func skip(_ delta: Int) {
        guard !busy, canSkip else { return }
        if isDemo { demoTrack((current + delta + 2) % 2, playing: isPlaying) }
        else if source == .local {
            loadLocal((current + delta + queue.count) % queue.count, autoplay: isPlaying)
        } else { send(delta < 0 ? .previous : .next) }
    }

    func seek(_ seconds: Double) {
        guard seconds.isFinite, canSeek, !busy else { return }
        let target = min(max(0, seconds), duration)
        if source != .local && !isDemo { send(.seek(target)); return }
        if !isDemo { local.seek(target) }
        setPosition(target)
        sampleTime = uptime
        if !visible { scheduleClock() }
    }

    private func setPosition(_ value: Double) {
        guard value.isFinite else { return }
        let next = min(duration, max(0, value))
        if position != next { position = next }
        let index = sheet?.index(at: next)
        if lyricIndex != index { lyricIndex = index }
    }

    func importLyrics(_ url: URL) {
        guard !isDemo, !title.isEmpty else { return }
        lyricTask?.cancel()
        lyricTask = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let sheet = try await Task.detached(priority: .userInitiated) { try LyricSheet.read(url) }.value
                guard !Task.isCancelled, let self else { return }
                self.install(sheet)
                self.status = ""
            } catch {
                guard !Task.isCancelled else { return }
                self?.status = (error as? LyricSheet.Failure) == .tooLarge ?
                    "歌词过长，请选择 256 KiB 以内的短文件" : "无法读取歌词，请检查文件格式或编码"
            }
        }
    }

    func clearLyrics() {
        lyricTask?.cancel()
        lyricTask = nil
        install(nil)
    }

    private func install(_ sheet: LyricSheet?) {
        self.sheet = sheet
        lyrics = sheet?.lines ?? []
        lyricsTimed = sheet?.timed ?? false
        lyricIndex = sheet?.index(at: position)
    }

    func setVisible(_ visible: Bool) {
        guard self.visible != visible else { return }
        self.visible = visible
        if visible && source != nil {
            if source != .local && !isDemo { send(.read) }
            if source == .local && !isDemo { sampleLocal(at: uptime) }
        }
        sampleTime = uptime
        pollAfter = sampleTime + (visible ? 2 : 15)
        updateMeter()
        scheduleClock()
    }

    private func scheduleClock() {
        clockTask?.cancel()
        clockTask = nil
        guard clockInterval != nil else { return }
        clockTask = Task { [weak self] in
            while !Task.isCancelled, let interval = self?.clockInterval {
                do { try await Task.sleep(for: .milliseconds(interval)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.advance()
            }
        }
    }

    var clockInterval: Int? {
        guard let source, source != .local || isPlaying, !isDemo || visible else { return nil }
        if !visible {
            if source != .local { return 15000 }
            // No progress UI or meter to feed. Wake near EOF for queue handoff,
            // with a bounded check for an earlier interruption.
            return Int(min(10, max(0.1, duration - position)) * 1000)
        }
        if !isPlaying { return 2000 }
        return levelsEnabled ? 100 : 250
    }

    func advance() {
        let now = uptime
        if source == .local && !isDemo {
            sampleLocal(at: now)
        } else if source != nil {
            if !isDemo && now >= pollAfter { send(.read) }
            if isPlaying && visible && (isDemo || hasPosition) {
                setPosition(position + max(0, now - sampleTime))
                if isDemo && position >= duration { next() }
            }
        }
        sampleTime = now
        guard visible, levelsEnabled, isPlaying else { return }
        let value: Double?
        if isDemo { value = Self.demoSample(position) }
        else if source == .local { value = local.level() }
        else { value = tapping ? tap.level() : nil }
        guard let value, value.isFinite else {
            if !levelHistory.isEmpty { levelHistory.removeAll() }
            return
        }
        levelHistory = Array(levelHistory.suffix(39)) + [min(1, max(0, value))]
    }

    private func sampleLocal(at now: Double) {
        guard isPlaying else { return }
        if local.isPlaying { setPosition(local.position); return }
        // AVAudioPlayer may rewind to zero at EOF. Distinguish a mid-track interruption.
        let ended = local.position >= duration || position + max(0, now - sampleTime) >= duration - 0.05
        if ended && current + 1 < queue.count {
            loadLocal(current + 1, autoplay: true)
        } else {
            isPlaying = false
            setPosition(ended ? duration : local.position)
            updateMeter()
            scheduleClock()
        }
    }

    func setLevelsEnabled(_ enabled: Bool) {
        guard source != nil else { return }
        levelsEnabled = enabled
        if !enabled { levelStatus = "未开启" }
        updateMeter()
    }

    private func stopMeter() {
        if tapping { tap.stop(); tapping = false }
        if !levelHistory.isEmpty { levelHistory.removeAll() }
    }

    private func updateMeter() {
        guard levelsEnabled else {
            stopMeter()
            if levelStatus != "未开启" && !levelStatus.hasPrefix("开启失败") { levelStatus = "未开启" }
            return
        }
        guard isPlaying else {
            stopMeter()
            if levelStatus != "等待播放" { levelStatus = "等待播放" }
            return
        }
        if isDemo { levelStatus = "模拟电平"; return }
        guard visible else {
            stopMeter()
            if levelStatus != "已暂停采样" { levelStatus = "已暂停采样" }
            return
        }
        if source == .local { levelStatus = "本地实测"; return }
        guard !tapping, let pid, let source else { return }
        do {
            guard remote.runningPID(source) == pid else { throw PlayerFailure.closed }
            try tap.start(pid: pid)
            tapping = true
            levelStatus = "正在监听 · 等待数据"
        } catch {
            tap.stop()
            levelsEnabled = false
            levelStatus = "开启失败 · " + ((error as? LocalizedError)?.errorDescription ?? "请检查权限和播放器状态")
        }
    }

    func setDemo(_ demo: Bool) {
        guard demo != isDemo else { return }
        disconnect()
        isDemo = demo
        if demo {
            source = .local
            levelsEnabled = true
            demoTrack(0, playing: true, start: 78)
        }
    }

    private func demoTrack(_ index: Int, playing: Bool, start: Double = 0) {
        current = index
        title = index == 0 ? "窗台的光" : "末班渡船"
        artist = "MacDeck"
        album = "城市速写"
        duration = index == 0 ? 196 : 164
        isPlaying = playing
        canSkip = true
        canSeek = true
        let text = index == 0 ? """
        [00:00]天刚亮，窗台还很安静
        [00:28]一张车票夹在书里
        [00:52]风把书页翻到夏天
        [01:12]沿着光的方向出发
        [01:36]小巷尽头传来自行车铃
        [02:02]今天的路比昨天长一点
        [02:44]回家时记得买束花
        """ : """
        [00:00]码头的灯次第亮起
        [00:40]船票上印着晚风
        [01:10]水面浮着一行窗户
        [01:58]岸边有人挥手
        [02:26]末班渡船慢慢靠岸
        """
        install(try? LyricSheet(text))
        setPosition(start)
        if playing && levelsEnabled {
            levelHistory = (0..<40).map { Self.demoSample(position + Double($0 - 39) / 10) }
        }
        sampleTime = uptime
        updateMeter()
        scheduleClock()
    }

    private static func demoSample(_ time: Double) -> Double {
        0.44 + 0.24 * sin(time * 4) + 0.16 * cos(time * 13) + 0.08 * sin(time * 22)
    }

    static func selfTest() -> [String] {
        let model = MediaModel()
        model.setDemo(true)
        guard model.isPlaying, model.lyricsTimed, model.lyricIndex == 3,
              model.levelHistory.count == 40 else { return ["音乐演示数据异常"] }
        model.togglePlayback()
        model.seek(52)
        guard !model.isPlaying, model.lyricIndex == 2 else { return ["音乐暂停或歌词定位异常"] }
        model.next()
        guard model.title == "末班渡船", model.position == 0 else { return ["演示队列异常"] }
        model.setDemo(false)
        guard model.source == nil, model.lyrics.isEmpty, model.levelHistory.isEmpty else { return ["演示退出清理异常"] }
        return []
    }
}
