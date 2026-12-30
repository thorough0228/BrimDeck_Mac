import CryptoKit
import Foundation
import Darwin

typealias DeckJSON = [String: Any]

// JSONSerialization bridges true and false to NSNumber as well.
func jsonInteger(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return number as? Int
}

/// Only this allowlisted, bounded value crosses the IPC boundary. Never forward tool stdin.
enum IntegrationEvent: Codable, Equatable {
    case session(AISession)
    case claude(windows: [AIWindow], tokens: Int?, updatedAt: Date)

    static let claudeLimits = [("five_hour", "5 小时"), ("seven_day", "7 天"), ("spend_limit", "消费限额")]

    static func hook(_ input: DeckJSON, provider: AIProvider, now: Date = Date()) -> IntegrationEvent? {
        guard let sourceID = input["session_id"] as? String, !sourceID.isEmpty,
              let name = input["hook_event_name"] as? String else { return nil }
        let state: AISessionState
        switch name {
        case "UserPromptSubmit", "PostToolUse", "PostToolUseFailure": state = .running
        case "PermissionRequest": state = .waiting
        case "Notification":
            guard ["permission_prompt", "elicitation_dialog"].contains(input["notification_type"] as? String) else { return nil }
            state = .waiting
        case "Stop", "SessionEnd": state = .finished
        case "StopFailure", "Interrupt": state = .failed
        default: return nil
        }
        let digest = SHA256.hash(data: Data(sourceID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return .session(AISession(id: provider.rawValue + "-" + digest, provider: provider, state: state, updatedAt: now))
    }

    static func status(_ input: DeckJSON, now: Date = Date()) -> IntegrationEvent? {
        let sessionID = (input["session_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input["context_window"] is DeckJSON || input["rate_limits"] is DeckJSON ||
                sessionID?.isEmpty == false else { return nil }
        let fields = input["rate_limits"] as? DeckJSON ?? [:]
        let windows = claudeLimits.compactMap { key, title -> AIWindow? in
            guard let item = fields[key] as? DeckJSON else { return nil }
            return AIWindow.read(title, used: item["used_percentage"], reset: item["resets_at"],
                                 now: now, isSpendLimit: key == "spend_limit")
        }
        var tokens: Int?
        if let context = input["context_window"] as? DeckJSON,
           let incoming = jsonInteger(context["total_input_tokens"]),
           let outgoing = jsonInteger(context["total_output_tokens"]),
           incoming >= 0, outgoing >= 0, incoming <= Int.max - outgoing, incoming + outgoing > 0 {
            tokens = incoming + outgoing
        }
        return .claude(windows: windows, tokens: tokens, updatedAt: now)
    }
}

extension AIWindow {
    static func read(_ title: String, used: Any?, reset: Any?, now: Date, isSpendLimit: Bool = false) -> AIWindow? {
        guard let number = used as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue >= 0,
              isSpendLimit || number.doubleValue <= 100 else { return nil }
        var date: Date?
        if let reset, !(reset is NSNull) {
            guard let seconds = reset as? NSNumber, CFGetTypeID(seconds) != CFBooleanGetTypeID(),
                  seconds.doubleValue > now.timeIntervalSince1970, seconds.doubleValue <= 4_102_444_800
            else { return nil }
            date = Date(timeIntervalSince1970: seconds.doubleValue)
        }
        return AIWindow(title: number.doubleValue > 100 ? "消费超限" : title,
                        usedPercent: number.doubleValue, resetsAt: date)
    }
}

private enum LocalChannel {
    enum Failure: Error { case unavailable }

    static func parent() -> URL? {
        // confstr is stable across GUI apps and CLIs, even when a tool overrides TMPDIR.
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, buf.count)
        guard n > 0, n <= buf.count else { return nil }
        return URL(fileURLWithPath: String(cString: buf), isDirectory: true).appendingPathComponent("MacDeck01")
    }

    static func validate(_ directory: URL, create: Bool) throws {
        if create && mkdir(directory.path, 0o700) != 0 && errno != EEXIST { throw Failure.unavailable }
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_uid == getuid(),
              (info.st_mode & S_IFMT) == S_IFDIR, (info.st_mode & 0o077) == 0
        else { throw Failure.unavailable }
    }

    static func connectSocket(_ fd: Int32, _ path: String, binding: Bool) throws {
        var address = sockaddr_un()
        let bytes = Array(path.utf8) + [UInt8(0)]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Failure.unavailable }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
                let size = socklen_t(MemoryLayout<sockaddr_un>.size)
                return binding ? Darwin.bind(fd, pointer, size) : Darwin.connect(fd, pointer, size)
            }
        }
        if result != 0 { throw Failure.unavailable }
    }

    static func makeSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard fd >= 0 else { throw Failure.unavailable }
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            close(fd)
            throw Failure.unavailable
        }
        return fd
    }
}

final class LocalReceiver {
    private let input: DispatchSourceRead
    private let path: String
    private let lock: Int32

    init(directory: URL? = nil, handle: @escaping (IntegrationEvent) -> Void) throws {
        guard let dir = directory ?? LocalChannel.parent() else { throw LocalChannel.Failure.unavailable }
        try LocalChannel.validate(dir, create: true)
        let lockFD = open(dir.appendingPathComponent("lock").path, O_CREAT | O_CLOEXEC | O_RDWR | O_NOFOLLOW, 0o600)
        guard lockFD >= 0 else { throw LocalChannel.Failure.unavailable }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else { close(lockFD); throw LocalChannel.Failure.unavailable }
        let name = dir.appendingPathComponent("app.sock").path
        var fd: Int32 = -1
        do {
            fd = try LocalChannel.makeSocket()
            // This lock is held throughout the receiver lifetime. Clean up after a crash.
            unlink(name)
            try LocalChannel.connectSocket(fd, name, binding: true)
        } catch {
            close(lockFD)
            if fd >= 0 { close(fd) }
            throw error
        }
        lock = lockFD
        path = name
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [fd] in
            var bytes = [UInt8](repeating: 0, count: 4096)
            for _ in 0..<24 {
                let count = recv(fd, &bytes, bytes.count, 0)
                if count < 0 { return }
                if count > 0, count < bytes.count,
                   let event = try? JSONDecoder().decode(IntegrationEvent.self, from: Data(bytes.prefix(count))) {
                    handle(event)
                }
            }
        }
        source.setCancelHandler { [fd] in close(fd) }
        input = source
        source.resume()
    }

    deinit {
        input.cancel()
        unlink(path)
        close(lock)
    }

    @discardableResult
    static func publish(_ event: IntegrationEvent, directory: URL? = nil) -> Bool {
        guard let dir = directory ?? LocalChannel.parent(),
              let data = try? JSONEncoder().encode(event), data.count < 4096 else { return false }
        do {
            try LocalChannel.validate(dir, create: false)
            let fd = try LocalChannel.makeSocket()
            defer { close(fd) }
            try LocalChannel.connectSocket(fd, dir.appendingPathComponent("app.sock").path, binding: false)
            return data.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) == $0.count }
        } catch { return false }
    }
}
