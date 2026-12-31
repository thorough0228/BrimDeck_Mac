import AppKit
import Darwin

enum PlayerCommand: Equatable {
    case read, toggle, previous, next, seek(Double), cycleMode, volumeUp, volumeDown
}

struct PlayerSnapshot: Equatable {
    let pid: pid_t
    var trackID = ""
    var title = ""
    var artist = ""
    var album = ""
    var duration = 0.0
    var position = -1.0
    var playing = false
    var seekable = false
    var canToggle = true
    var canSkip = true
    var playbackKnown = true
    var artworkData: Data? = nil
    var playbackMode: String? = nil
    var canChangeMode = false
    var canAdjustVolume = false
}

enum PlayerFailure: Error {
    case closed, denied, timeout, unavailable, unsupported
    case accessibilityDenied, neteaseUnavailable
    func message(_ source: MediaSource) -> String {
        switch self {
        case .closed: return "请先打开" + source.title + "，再连接"
        case .denied: return "请在系统设置的「隐私与安全性 → 自动化」中允许控制，再连接"
        case .timeout: return "播放器响应超时，请重新连接"
        case .unavailable: return "播放器未响应，请检查后重连"
        case .unsupported: return source == .netease ? "网易云音乐当前菜单不支持此操作" : "当前曲目不支持此操作"
        case .accessibilityDenied: return "请在系统设置的「隐私与安全性 → 辅助功能」中允许 MacDeck，再连接"
        case .neteaseUnavailable: return "请检查网易云音乐的「控制」菜单是否可用，再连接"
        }
    }
}

protocol PlayerRemote: Sendable {
    func perform(_ command: PlayerCommand, source: MediaSource, pid: pid_t?) async throws -> PlayerSnapshot
    func runningPID(_ source: MediaSource) -> pid_t?
}

extension MediaSource {
    var bundleID: String? {
        switch self {
        case .music: return "com.apple.Music"
        case .spotify: return "com.spotify.client"
        case .netease: return "com.netease.163music"
        case .local: return nil
        }
    }
}

/// AppleScript runs serially here. The dedicated menu adapter serializes its own requests.
actor PlayerAutomation: PlayerRemote {
    private let lookup: @Sendable (MediaSource) -> pid_t?
    private let menuCommand: @Sendable (PlayerCommand, pid_t) async throws -> PlayerSnapshot

    init(lookup: @escaping @Sendable (MediaSource) -> pid_t? = { findPID($0) },
         menuCommand: @escaping @Sendable (PlayerCommand, pid_t) async throws -> PlayerSnapshot = {
             try await NeteasePlayer.perform($0, pid: $1)
         }) {
        self.lookup = lookup
        self.menuCommand = menuCommand
    }

    nonisolated func runningPID(_ source: MediaSource) -> pid_t? { lookup(source) }

    private static func findPID(_ source: MediaSource) -> pid_t? {
        guard let bundle = source.bundleID else { return nil }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
            .filter { !$0.isTerminated && $0.isFinishedLaunching && $0.processIdentifier > 0 }
        if source == .netease && apps.count != 1 { return nil }
        return apps.first?.processIdentifier
    }

    func perform(_ command: PlayerCommand, source: MediaSource, pid: pid_t?) async throws -> PlayerSnapshot {
        try Task.checkCancellation()
        guard let current = runningPID(source), current > 0, pid == nil || pid == current else { throw PlayerFailure.closed }
        if source == .netease {
            if case let .seek(value) = command, !value.isFinite || !(0...604800).contains(value) {
                throw PlayerFailure.unsupported
            }
            let snapshot = try await menuCommand(command, current)
            try Task.checkCancellation()
            guard snapshot.pid == current, current == runningPID(source) else { throw PlayerFailure.closed }
            return snapshot
        }
        let script = try Self.script(source, command)
        let data = try Self.run(URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", script],
                                timeout: pid == nil ? 15 : 5)
        guard current == runningPID(source) else { throw PlayerFailure.closed }
        return try Self.decode(data, source: source, pid: current)
    }

    // Only fixed application IDs, known commands and bounded integers enter the program.
    // Track metadata is returned as data and is never executed or passed back as source.
    nonisolated static func script(_ source: MediaSource, _ command: PlayerCommand) throws -> String {
        guard source == .music || source == .spotify, let bundle = source.bundleID else {
            throw PlayerFailure.unsupported
        }
        let shuffle = source == .spotify ? "shuffling" : "shuffle enabled"
        let repeatState = source == .spotify ? "repeating" : "song repeat"
        let repeatOff = source == .spotify ? "false" : "off"
        let repeatOn = source == .spotify ? "true" : "all"
        let action: String
        switch command {
        case .read: action = ""
        case .toggle: action = "playpause"
        case .previous: action = "previous track"
        case .next: action = "next track"
        case .volumeUp: action = """
            set outputLevel to sound volume
            if outputLevel > 95 then set outputLevel to 95
            set sound volume to outputLevel + 5
            """
        case .volumeDown: action = """
            set outputLevel to sound volume
            if outputLevel < 5 then set outputLevel to 5
            set sound volume to outputLevel - 5
            """
        case .cycleMode:
            let single = source == .music ? "else if song repeat is all then\nset song repeat to one" : ""
            action = """
                if \(shuffle) then
                    set \(shuffle) to false
                    set \(repeatState) to \(repeatOff)
                else if \(repeatState) is \(repeatOff) then
                    set \(repeatState) to \(repeatOn)
                \(single)
                else
                    set \(repeatState) to \(repeatOff)
                    set \(shuffle) to true
                end if
                """
        case .seek(let seconds):
            guard seconds.isFinite, (0...604800).contains(seconds) else { throw PlayerFailure.unsupported }
            action = "set player position to (" + String(Int((seconds * 1000).rounded())) + " / 1000)"
        }
        let identifier = source == .spotify ? "id" : "persistent ID"
        let single = source == .music ? "else if song repeat is one then\nset modeCode to \"one\"" : ""
        return """
        try
            if application id "\(bundle)" is not running then return "error:-600"
            set sep to ASCII character 31
            with timeout of 4 seconds
                tell application id "\(bundle)"
                    \(action)
                    if player state is stopped then return "empty"
                    set playingFlag to (player state is playing)
                    set songRef to current track
                    if songRef is missing value then return "empty"
                    set songTitle to name of songRef
                    if songTitle is missing value then return "empty"
                    set tokenID to ""
                    set who to ""
                    set recordName to ""
                    set trackLength to 0
                    set elapsedTime to -1
                    try
                        set tokenID to \(identifier) of songRef as text
                    end try
                    try
                        if artist of songRef is not missing value then set who to artist of songRef as text
                    end try
                    try
                        if album of songRef is not missing value then set recordName to album of songRef as text
                    end try
                    try
                        set trackLength to duration of songRef as real
                    end try
                    try
                        set elapsedTime to player position as real
                    end try
                    set modeCode to ""
                    try
                        if \(shuffle) then
                            set modeCode to "shuffle"
                        else if \(repeatState) is \(repeatOn) then
                            set modeCode to "repeat"
                        \(single)
                        else if \(repeatState) is \(repeatOff) then
                            set modeCode to "ordered"
                        end if
                    end try
                    set volumeFlag to "no"
                    try
                        if (sound volume) is not missing value then set volumeFlag to "yes"
                    end try
                    return "ok" & sep & playingFlag & sep & trackLength & sep & elapsedTime & sep & tokenID & sep & songTitle & sep & who & sep & recordName & sep & modeCode & sep & volumeFlag
                end tell
            end timeout
        on error number errNum
            return "error:" & errNum
        end try
        """
    }

    nonisolated static func decode(_ data: Data, source: MediaSource, pid: pid_t) throws -> PlayerSnapshot {
        guard source == .music || source == .spotify else { throw PlayerFailure.unsupported }
        guard let response = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
        else { throw PlayerFailure.unavailable }
        switch response {
        case "empty", "error:-1728": return PlayerSnapshot(pid: pid)
        case "error:-600", "error:-609": throw PlayerFailure.closed
        case "error:-1743", "error:-1744", "error:-128": throw PlayerFailure.denied
        case "error:-1712": throw PlayerFailure.timeout
        case "error:-1708", "error:-10000", "error:-10006": throw PlayerFailure.unsupported
        default: break
        }
        let parts = response.components(separatedBy: "\u{1f}")
        guard parts.count == 10, parts[0] == "ok", ["true", "false"].contains(parts[1]),
              let length = Double(parts[2].replacingOccurrences(of: ",", with: ".")),
              let time = Double(parts[3].replacingOccurrences(of: ",", with: ".")),
              length.isFinite, time.isFinite else { throw PlayerFailure.unavailable }
        let seconds = source == .spotify ? length / 1000 : length
        guard (0...604800).contains(seconds) else { throw PlayerFailure.unavailable }
        func clean(_ value: String) -> String {
            String(value.prefix(512)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let title = clean(parts[5])
        guard !title.isEmpty else { return PlayerSnapshot(pid: pid) }
        let position = time >= 0 && time <= 604800 && (seconds == 0 || time <= seconds) ? time : -1
        let modes = ["ordered": "顺序播放", "repeat": source == .spotify ? "重复播放" : "列表循环",
                     "one": "单曲循环", "shuffle": "随机播放"]
        let mode = modes[parts[8]]
        return PlayerSnapshot(pid: pid, trackID: clean(parts[4]), title: title, artist: clean(parts[6]),
                              album: clean(parts[7]), duration: seconds, position: position,
                              playing: parts[1] == "true", seekable: seconds > 0 && position >= 0,
                              playbackMode: mode, canChangeMode: mode != nil, canAdjustVolume: parts[9] == "yes")
    }

    nonisolated static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval) throws -> Data {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let fd = pipe.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { throw PlayerFailure.unavailable }
        try Task.checkCancellation()
        try process.run()
        var complete = false
        defer {
            if !complete && process.isRunning { kill(process.processIdentifier, SIGKILL) }
            try? pipe.fileHandleForReading.close()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let result = poll(&pfd, 1, 75)
            if result == 0 || (result < 0 && errno == EINTR) { continue }
            guard result > 0 else { throw PlayerFailure.unavailable }
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count == 0 {
                guard !bytes.isEmpty else { throw PlayerFailure.unavailable }
                complete = true
                return bytes
            }
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard count > 0, bytes.count + count <= 65536 else { throw PlayerFailure.unavailable }
            bytes.append(contentsOf: buffer.prefix(count))
        }
        throw PlayerFailure.timeout
    }
}
