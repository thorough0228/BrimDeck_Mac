import AppKit
import Darwin

enum PlayerCommand: Equatable {
    case read, toggle, previous, next, seek(Double)
}

struct PlayerSnapshot: Equatable {
    let pid: pid_t
    var trackID = ""
    var title = ""
    var artist = ""
    var album = ""
    var duration = 0.0
    var position = 0.0
    var playing = false
    var seekable = false
}

enum PlayerFailure: Error {
    case closed, denied, timeout, unavailable, unsupported
    func message(_ source: MediaSource) -> String {
        switch self {
        case .closed: return "请先打开" + source.title + "，再连接"
        case .denied: return "请在系统设置的「隐私与安全性 → 自动化」中允许控制，再连接"
        case .timeout: return "播放器响应超时，请重新连接"
        case .unavailable: return "播放器未响应，请检查后重连"
        case .unsupported: return "当前曲目不支持此操作"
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
        case .local: return nil
        }
    }
}

/// An actor serializes all commands, including a cancelled child's teardown.
/// No application lookup is performed by the initializer.
actor PlayerAutomation: PlayerRemote {
    nonisolated func runningPID(_ source: MediaSource) -> pid_t? {
        guard let bundle = source.bundleID else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
            .first { !$0.isTerminated && $0.isFinishedLaunching && $0.processIdentifier > 0 }?.processIdentifier
    }

    func perform(_ command: PlayerCommand, source: MediaSource, pid: pid_t?) async throws -> PlayerSnapshot {
        try Task.checkCancellation()
        guard let current = runningPID(source), pid == nil || pid == current else { throw PlayerFailure.closed }
        let script = try Self.script(source, command)
        let data = try Self.run(URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", script],
                                timeout: pid == nil ? 15 : 5)
        guard current == runningPID(source) else { throw PlayerFailure.closed }
        return try Self.decode(data, source: source, pid: current)
    }

    // Only fixed application IDs, known commands and bounded integers enter the program.
    // Track metadata is returned as data and is never executed or passed back as source.
    nonisolated static func script(_ source: MediaSource, _ command: PlayerCommand) throws -> String {
        guard let bundle = source.bundleID else { throw PlayerFailure.unsupported }
        let action: String
        switch command {
        case .read: action = ""
        case .toggle: action = "playpause"
        case .previous: action = "previous track"
        case .next: action = "next track"
        case .seek(let seconds):
            guard seconds.isFinite, (0...604800).contains(seconds) else { throw PlayerFailure.unsupported }
            action = "set player position to (" + String(Int((seconds * 1000).rounded())) + " / 1000)"
        }
        let identifier = source == .spotify ? "id" : "persistent ID"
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
                    return "ok" & sep & playingFlag & sep & trackLength & sep & elapsedTime & sep & tokenID & sep & songTitle & sep & who & sep & recordName
                end tell
            end timeout
        on error number errNum
            return "error:" & errNum
        end try
        """
    }

    nonisolated static func decode(_ data: Data, source: MediaSource, pid: pid_t) throws -> PlayerSnapshot {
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
        guard parts.count == 8, parts[0] == "ok", ["true", "false"].contains(parts[1]),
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
        return PlayerSnapshot(pid: pid, trackID: clean(parts[4]), title: title, artist: clean(parts[6]),
                              album: clean(parts[7]), duration: seconds, position: min(max(time, 0), seconds),
                              playing: parts[1] == "true", seekable: seconds > 0 && time >= 0)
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
