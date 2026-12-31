import Foundation
import Combine

enum MediaSource: String, CaseIterable, Identifiable {
    case local, music, spotify, netease
    var id: String { rawValue }
    var title: String {
        switch self {
        case .local: return "本地"
        case .music: return "音乐"
        case .spotify: return "Spotify"
        case .netease: return "网易云音乐"
        }
    }
}

@MainActor
final class MediaModel: ObservableObject {
    @Published private(set) var source: MediaSource?
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var album = ""
    @Published private(set) var artworkData: Data?
    @Published private(set) var playbackMode: String?
    @Published private(set) var canChangeMode = false
    @Published private(set) var canFavorite = false
    @Published private(set) var isFavorite = false
    @Published private(set) var spectrum: [Double] = []
    @Published private(set) var localVolume = 1.0
    @Published private(set) var canAdjustVolume = false
    @Published private(set) var canReadNeteaseWindow = false
    @Published private(set) var readingNeteaseWindow = false
    @Published private(set) var neteaseProgress: Double?
    @Published private(set) var estimatedLyricTime: Double?
    @Published private(set) var lyricDurationHint: Double?
    @Published private(set) var isPlaying = false
    @Published private(set) var playbackKnown = false
    @Published private(set) var canToggle = false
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
    typealias MetadataReader = @Sendable (URL) async -> (title: String, artist: String, album: String, artwork: Data?)
    private let metadata: MetadataReader?
    private let favorites: MusicFavorites
    private let windowReader: MusicWindowReading?
    private var sharingID: UUID?
    private var windowTrack = false
    private var skippedTrack: (title: String, artist: String, album: String, until: Double)?
    private var favoriteID: String?
    private var metadataTask: Task<Void, Never>?
    private var confirmation: Task<Void, Never>?
    private var pendingSeek: (target: Double, started: Double, fallback: Double)?
    private var seekDeadline: Task<Void, Never>?
    private var lyricCache = SessionLyrics()
    private var lyricKey: String?
    private var lyricExpiry: Task<Void, Never>?
    private var mode: QueueMode = .ordered
    private var shuffle = ShuffleQueue()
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
    private let clock: () -> TimeInterval
    private var uptime: Double { clock() }

    convenience init() {
        let reader: MusicWindowReading?
        if #available(macOS 15.2, *) { reader = NeteaseWindowReader() } else { reader = nil }
        self.init(local: LocalAudioPlayer(), tap: PlayerLevelTap(), remote: PlayerAutomation(),
                  metadata: { await AudioFileMetadata.read($0) }, favorites: .localPreferences(), windowReader: reader)
    }

    init(local: QueuePlayer, tap: ProcessMeter, remote: PlayerRemote,
         metadata: MetadataReader? = nil, favorites: MusicFavorites? = nil, windowReader: MusicWindowReading? = nil,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
        self.windowReader = windowReader
        self.metadata = metadata
        self.favorites = favorites ?? MusicFavorites()
        self.local = local
        self.tap = tap
        self.remote = remote
    }

    deinit {
        clockTask?.cancel()
        request?.cancel()
        metadataTask?.cancel()
        confirmation?.cancel()
        seekDeadline?.cancel()
        lyricExpiry?.cancel()
        lyricTask?.cancel()
    }

    func disconnect() {
        stopWindowReading()
        canReadNeteaseWindow = false
        clockTask?.cancel()
        clockTask = nil
        request?.cancel()
        request = nil
        metadataTask?.cancel()
        metadataTask = nil
        confirmation?.cancel()
        confirmation = nil
        endSeek()
        detachLyrics()
        lyricCache = SessionLyrics()
        lyricExpiry?.cancel()
        lyricExpiry = nil
        stopMeter()
        if source == .local && !isDemo { local.stop() }
        queue.removeAll()
        mode = .ordered
        shuffle = ShuffleQueue()
        artworkData = nil
        playbackMode = nil
        setFavoriteID(nil)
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
        resetControls()
        busy = false
        canSeek = false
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
        position = -1
        send(.read)
        scheduleClock()
    }

    func setNeteaseWindowReading(_ enabled: Bool) {
        guard enabled else { stopWindowReading(); return }
        guard canReadNeteaseWindow, !readingNeteaseWindow, !busy, !isDemo, visible,
              source == .netease, let pid, let windowReader else { return }
        guard remote.runningPID(.netease) == pid else {
            disconnect()
            status = PlayerFailure.closed.message(.netease)
            return
        }
        let token = UUID()
        sharingID = token
        readingNeteaseWindow = true
        status = ""
        windowReader.start(pid: pid, onUpdate: { [weak self] title, artist, album, cover, progress in
            guard let self, self.sharingID == token, self.visible, self.source == .netease, self.pid == pid else { return }
            guard self.remote.runningPID(.netease) == pid else {
                self.disconnect()
                self.status = PlayerFailure.closed.message(.netease)
                return
            }
            self.receiveWindow(title, artist, album, cover, progress)
        }, onStop: { [weak self] reason in
            guard let self, self.sharingID == token else { return }
            self.stopWindowReading(notify: false)
            self.status = reason
        })
    }

    private func stopWindowReading(notify: Bool = true) {
        guard sharingID != nil else { return }
        sharingID = nil
        readingNeteaseWindow = false
        skippedTrack = nil
        clearWindowTrack()
        if notify { windowReader?.stop() }
    }

    private func clearWindowTrack() {
        neteaseProgress = nil
        guard windowTrack else { return }
        windowTrack = false
        detachLyrics()
        setFavoriteID(nil)
        trackID = ""
        title = ""
        artist = ""
        album = ""
        artworkData = nil
    }

    private func receiveWindow(_ name: String, _ who: String, _ record: String, _ cover: Data?, _ progress: Double?) {
        let name = String(name.prefix(512)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { clearWindowTrack(); return }
        let who = String(who.prefix(512)).trimmingCharacters(in: .whitespacesAndNewlines)
        let record = String(record.prefix(512)).trimmingCharacters(in: .whitespacesAndNewlines)
        if let skippedTrack {
            if uptime >= skippedTrack.until { self.skippedTrack = nil }
            else if skippedTrack.title == name && (who.isEmpty || skippedTrack.artist == who)
                && (record.isEmpty || skippedTrack.album == record) { return }
        }
        if !windowTrack || title != name || artist != who || album != record {
            endSeek()
            detachLyrics()
            clearLevels()
            windowTrack = true
            title = name
            artist = who
            album = record
            trackID = ""
            setFavoriteID(who.isEmpty ? nil : MusicFavorites.id(["netease", "labels", name, who, record]))
        }
        let data = cover.flatMap { (1...8_388_608).contains($0.count) ? $0 : nil }
        if artworkData != data { artworkData = data }
        let ratio = progress.flatMap { (0...1).contains($0) ? $0 : nil }
        if neteaseProgress != ratio {
            neteaseProgress = ratio
            updateLyricClock()
        }
    }

    private func send(_ command: PlayerCommand) {
        guard let source, source != .local, !isDemo, !busy else { return }
        if command == .read && request != nil { return }
        if windowTrack && (command == .next || command == .previous) {
            skippedTrack = (title, artist, album, uptime + 2)
            clearWindowTrack()
        }
        confirmation?.cancel()
        confirmation = nil
        request?.cancel() // a control may supersede a background poll
        if pid == nil || command != .read || (source == .netease && !canToggle && !canSkip) { busy = true }
        request = Task { [weak self, remote, pid] in
            do {
                try Task.checkCancellation()
                let update = try await remote.perform(command, source: source, pid: pid)
                guard !Task.isCancelled, let self, self.source == source else { return }
                guard update.pid > 0, pid == nil || update.pid == pid else { throw PlayerFailure.closed }
                self.request = nil
                if self.busy { self.busy = false }
                self.apply(update, command: command)
                if command != .read, self.visible {
                    // A press may return the old state. Confirm once, never repeat the action.
                    self.confirmation = Task { [weak self] in
                        do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
                        guard !Task.isCancelled, let self, self.visible,
                              self.source == source, self.pid == update.pid else { return }
                        self.confirmation = nil
                        self.send(.read)
                    }
                }
            } catch {
                guard !Task.isCancelled, let self, self.source == source else { return }
                let failure = error as? PlayerFailure ?? .unavailable
                if failure == .unsupported, pid != nil, command != .read {
                    self.busy = false
                    self.request = nil
                    switch command {
                    case .seek:
                        self.endSeek(restore: true)
                        self.seekRejected = true
                        self.canSeek = false
                    case .cycleMode: self.canChangeMode = false
                    case .volumeUp, .volumeDown: self.canAdjustVolume = false
                    case .toggle, .next, .previous:
                        self.skippedTrack = nil
                        self.resetControls()
                        self.stopMeter()
                    case .read: break
                    }
                } else {
                    self.disconnect()
                }
                self.status = failure.message(source)
            }
        }
    }

    private func resetControls() {
        playbackKnown = false
        isPlaying = false
        canToggle = false
        canSkip = false
        canAdjustVolume = false
        canChangeMode = false
        canSeek = false
    }

    private func setFavoriteID(_ id: String?) {
        guard id != favoriteID else { return }
        favoriteID = id
        canFavorite = id != nil
        isFavorite = id.map(favorites.contains) ?? false
    }

    private func apply(_ update: PlayerSnapshot, command: PlayerCommand) {
        guard let source else { return }
        pid = update.pid
        let readable = source == .netease && visible && windowReader != nil
        if canReadNeteaseWindow != readable { canReadNeteaseWindow = readable }
        let available = source == .netease || !update.title.isEmpty
        let known = available && update.playbackKnown
        let playing = known && update.playing
        let toggle = available && update.canToggle
        let skip = available && update.canSkip
        if playbackKnown != known { playbackKnown = known }
        if isPlaying != playing { isPlaying = playing }
        if canToggle != toggle { canToggle = toggle }
        if canSkip != skip { canSkip = skip }
        if canAdjustVolume != update.canAdjustVolume { canAdjustVolume = update.canAdjustVolume }
        if playbackMode != update.playbackMode { playbackMode = update.playbackMode }
        if canChangeMode != update.canChangeMode { canChangeMode = update.canChangeMode }

        let changed = !windowTrack && (trackID != update.trackID || title != update.title ||
            artist != update.artist || album != update.album)
        if changed || (!windowTrack && (command == .next || command == .previous)) {
            endSeek()
            detachLyrics()
            clearLevels()
            seekRejected = false
            if !windowTrack && !update.trackID.isEmpty && !update.title.isEmpty {
                restoreLyrics(for: MusicFavorites.id([source.rawValue, update.trackID, update.title,
                                                       update.artist, update.album]))
            }
        }
        if changed {
            trackID = update.trackID
            title = update.title
            artist = update.artist
            album = update.album
            let key = trackID.isEmpty ? [source.rawValue, "labels", title, artist, album]
                                      : [source.rawValue, "id", trackID]
            setFavoriteID(title.isEmpty || (trackID.isEmpty && artist.isEmpty && album.isEmpty) ?
                          nil : MusicFavorites.id(key))
        }
        let cover = update.artworkData.flatMap { !title.isEmpty && (1...8_388_608).contains($0.count) ? $0 : nil }
        if !windowTrack && artworkData != cover { artworkData = cover }
        let length = (0...604800).contains(update.duration) ? update.duration : 0
        if duration != length { duration = length }
        hasPosition = (0...604800).contains(update.position) && (length == 0 || update.position <= length)
            && (source != .netease || length > 0)
        let seekable = hasPosition && update.seekable && duration > 0 && !seekRejected
        if canSeek != seekable { canSeek = seekable }
        let actual = hasPosition ? update.position : -1
        if let seek = pendingSeek, known, seekable {
            let delta = actual - seek.target
            let elapsed = playing ? max(0, uptime - seek.started) : 0
            if delta >= -0.5 && delta <= elapsed + 0.5 {
                endSeek()
            } else {
                pendingSeek?.fallback = actual
            }
        } else { endSeek() }
        setPosition(pendingSeek?.target ?? actual)
        if !available {
            if status != "请在播放器中选择曲目" { status = "请在播放器中选择曲目" }
        } else if !status.isEmpty && (changed || command != .read || status == PlayerFailure.unsupported.message(source)) {
            status = ""
        }
        sampleTime = uptime
        pollAfter = sampleTime + (visible ? 2 : 15)
        updateMeter()
        scheduleClock()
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
        metadataTask?.cancel()
        detachLyrics()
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
        let url = queue[index]
        title = url.deletingPathExtension().lastPathComponent
        artist = ""
        album = ""
        artworkData = nil
        duration = local.duration
        setFavoriteID(MusicFavorites.id(["local", url.standardizedFileURL.path, String(duration)]))
        if let metadata {
            metadataTask = Task { [weak self] in
                let info = await metadata(url)
                guard !Task.isCancelled, let self, self.source == .local, !self.isDemo,
                      self.current == index, self.queue[index] == url else { return }
                if !info.title.isEmpty { self.title = info.title }
                self.artist = info.artist
                self.album = info.album
                self.artworkData = info.artwork
                self.metadataTask = nil
            }
        }
        playbackMode = mode.rawValue
        canChangeMode = true
        canAdjustVolume = true
        local.volume = localVolume
        setPosition(0)
        restoreLyrics(for: SessionLyrics.fileKey(url))
        canSeek = true
        canToggle = true
        playbackKnown = true
        canSkip = queue.count > 1
        isPlaying = autoplay && local.play()
        status = autoplay && !isPlaying ? "无法播放，请检查输出设备" : ""
        sampleTime = uptime
        updateMeter()
        scheduleClock()
    }

    func seekToLyric(_ index: Int) {
        guard canSeek, let target = sheet?.cue(at: index), target <= duration else { return }
        seek(target)
    }

    func adjustVolume(up: Bool) {
        guard canAdjustVolume, !busy, !isDemo else { return }
        if source == .local { setLocalVolume(localVolume + (up ? 0.05 : -0.05)) }
        else { send(up ? .volumeUp : .volumeDown) }
    }

    func setLocalVolume(_ value: Double) {
        guard source == .local, !isDemo, value.isFinite else { return }
        local.volume = min(1, max(0, value))
        localVolume = local.volume
    }

    func cycleMode() {
        guard canChangeMode, !busy else { return }
        if source != .local { send(.cycleMode); return }
        mode = mode.next
        shuffle = ShuffleQueue()
        playbackMode = mode.rawValue
    }

    func toggleFavorite() {
        guard canFavorite, !busy, !isDemo, let favoriteID else { return }
        isFavorite = favorites.toggle(favoriteID)
    }

    func togglePlayback() {
        guard canToggle, !busy else { return }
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
        endSeek(restore: true)
        if isDemo { demoTrack((current + delta + 2) % 2, playing: isPlaying) }
        else if source == .local {
            let index = mode == .shuffle ? shuffle.move(from: current, count: queue.count, backwards: delta < 0)
                                         : (current + delta + queue.count) % queue.count
            loadLocal(index, autoplay: isPlaying)
        } else { send(delta < 0 ? .previous : .next) }
    }

    func seek(_ seconds: Double) {
        guard seconds.isFinite, canSeek, !busy else { return }
        let target = min(max(0, seconds), duration)
        if source != .local && !isDemo {
            let fallback = pendingSeek?.fallback ?? position
            endSeek()
            pendingSeek = (target, uptime, fallback)
            setPosition(target)
            seekDeadline = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(1800)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.endSeek(restore: true)
                self.send(.read)
            }
            send(.seek(target))
            return
        }
        if !isDemo { local.seek(target) }
        setPosition(target)
        sampleTime = uptime
        if !visible { scheduleClock() }
    }

    private func endSeek(restore: Bool = false) {
        seekDeadline?.cancel()
        seekDeadline = nil
        if restore, let pendingSeek { setPosition(pendingSeek.fallback) }
        pendingSeek = nil
    }

    private func setPosition(_ value: Double) {
        guard value.isFinite else { return }
        let next = value < 0 ? -1 : (duration > 0 ? min(duration, value) : value)
        if position != next { position = next }
        updateLyricClock()
    }

    private func updateLyricClock() {
        let estimate = source == .netease && windowTrack && !artist.isEmpty && position < 0 && !canSeek
        let hint = estimate && neteaseProgress != nil ? sheet?.durationHint : nil
        let time = hint.flatMap { seconds in neteaseProgress.map { $0 * seconds } }
        if lyricDurationHint != hint { lyricDurationHint = hint }
        if estimatedLyricTime != time { estimatedLyricTime = time }
        let next = time ?? position
        let timed = next >= 0 && sheet?.timed == true
        if lyricsTimed != timed { lyricsTimed = timed }
        let index = timed ? sheet?.index(at: next) : nil
        if lyricIndex != index { lyricIndex = index }
    }

    func importLyrics(_ url: URL) {
        guard !isDemo, !busy, !title.isEmpty else { return }
        lyricTask?.cancel()
        lyricTask = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let sheet = try await Task.detached(priority: .userInitiated) { try LyricSheet.read(url) }.value
                guard !Task.isCancelled, let self else { return }
                self.lyricCache.put(sheet, for: self.lyricKey, now: Date())
                self.scheduleLyricExpiry()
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
        lyricCache.put(nil, for: lyricKey, now: Date())
        scheduleLyricExpiry()
        clearCurrentLyrics()
    }

    private func detachLyrics() {
        lyricKey = nil
        clearCurrentLyrics()
    }

    private func clearCurrentLyrics() {
        lyricTask?.cancel()
        lyricTask = nil
        install(nil)
    }

    private func restoreLyrics(for key: String?) {
        lyricKey = key
        if let previous = lyricCache.lookup(key, now: Date()) { install(previous) }
    }

    private func scheduleLyricExpiry() {
        lyricExpiry?.cancel()
        lyricExpiry = nil
        guard let expiry = lyricCache.nextExpiry else { return }
        lyricExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, expiry.timeIntervalSinceNow))) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.lyricCache.expire(at: Date())
            self.scheduleLyricExpiry()
        }
    }

    private func install(_ sheet: LyricSheet?) {
        self.sheet = sheet
        lyrics = sheet?.lines ?? []
        updateLyricClock()
    }

    func setVisible(_ visible: Bool) {
        guard self.visible != visible else { return }
        self.visible = visible
        if !visible {
            endSeek(restore: true)
            confirmation?.cancel()
            confirmation = nil
        }
        if !visible && source == .netease {
            stopWindowReading()
            canReadNeteaseWindow = false
            // Stop accessibility requests while hidden. Revalidate the same PID on return.
            request?.cancel()
            request = nil
            busy = false
            if pid == nil { disconnect(); return }
            resetControls()
            hasPosition = false
            setPosition(-1)
            artworkData = nil
            playbackMode = nil
        }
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
        if source == .netease && !visible { return nil }
        if !visible {
            if source != .local { return 15000 }
            // No progress UI or meter to feed. Wake near EOF for queue handoff,
            // with a bounded check for an earlier interruption.
            return Int(min(10, max(0.1, duration - position)) * 1000)
        }
        if tapping { return 100 }
        if !isPlaying || (source != .local && !hasPosition) { return 2000 }
        return levelsEnabled ? 100 : 250
    }

    func advance() {
        let now = uptime
        if source == .local && !isDemo {
            sampleLocal(at: now)
        } else if source != nil {
            if source == .netease && !visible { return }
            if !isDemo && now >= pollAfter { send(.read) }
            if visible && !isDemo && hasPosition && now > pollAfter + 1 {
                hasPosition = false
                canSeek = false
                setPosition(-1)
            }
            if isPlaying && visible && pendingSeek == nil && (isDemo || hasPosition) {
                setPosition(position + max(0, now - sampleTime))
                if isDemo && position >= duration { next() }
            }
        }
        sampleTime = now
        guard visible, levelsEnabled, isPlaying || tapping else { return }
        let bands = isDemo ? [] : source == .local ? local.spectrum() : tapping ? tap.spectrum() : []
        let valid = bands.count <= 512 && bands.allSatisfy(\.isFinite) ? bands.map { min(1, max(0, $0)) } : []
        if spectrum != valid { spectrum = valid }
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
        if ended && mode == .single {
            local.seek(0)
            setPosition(0)
            isPlaying = local.play()
            if !isPlaying { status = "无法播放，请检查输出设备" }
            updateMeter()
            scheduleClock()
        } else if ended && mode == .shuffle {
            loadLocal(shuffle.move(from: current, count: queue.count, backwards: false), autoplay: true)
        } else if ended && (current + 1 < queue.count || mode == .loop) {
            loadLocal((current + 1) % queue.count, autoplay: true)
        } else {
            isPlaying = false
            setPosition(ended ? duration : local.position)
            updateMeter()
            scheduleClock()
        }
    }

    func setLevelsEnabled(_ enabled: Bool) {
        guard source != nil, !enabled || source == .local || (visible && pid != nil) else { return }
        levelsEnabled = enabled
        if !enabled { levelStatus = "未开启" }
        updateMeter()
        scheduleClock()
    }

    private func clearLevels() {
        if !levelHistory.isEmpty { levelHistory.removeAll() }
        if !spectrum.isEmpty { spectrum.removeAll() }
    }

    private func stopMeter() {
        if tapping { tap.stop(); tapping = false }
        clearLevels()
    }

    private func updateMeter() {
        guard levelsEnabled else {
            stopMeter()
            if levelStatus != "未开启" && !levelStatus.hasPrefix("开启失败") { levelStatus = "未开启" }
            return
        }
        guard isPlaying || (source == .netease && !playbackKnown && visible && (canToggle || canSkip)) else {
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
        playbackKnown = true
        canToggle = true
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
