import Darwin
import Foundation

/// Single, user-selected JSON file. No folder scanning, network client or executable adapters.
enum CustomUsageFile {
    static let lifetime: TimeInterval = 15 * 60
    private static let maximumBytes = 64 * 1024

    static func isLocalJSON(_ url: URL) -> Bool {
        guard url.isFileURL, url.baseURL == nil, url.host?.isEmpty != false, url.user == nil,
              url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              !url.hasDirectoryPath, url.pathExtension.lowercased() == "json" else { return false }
        let path = url.path
        return path.hasPrefix("/") && !path.contains("\0") && !path.hasPrefix("//")
            && !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." })
    }

    static func read(_ url: URL) async -> CustomUsageSnapshot {
        guard isLocalJSON(url), !Task.isCancelled else { return .init(message: "请选择本机 JSON 文件") }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: load(url))
            }
        }
    }

    private static func load(_ url: URL) -> CustomUsageSnapshot {
        let fileError = CustomUsageSnapshot(message: "文件不可用，请重新选择")
        let path = url.path
        // Check mount type before opening the file. Avoid following links, waiting for a named
        // pipe or downloading a placeholder. Verify the live descriptor before reading bytes.
        var volume = statfs()
        guard statfs(path, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { return fileError }
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return fileError }
        defer { close(fd) }
        var meta = stat()
        guard fstat(fd, &meta) == 0, meta.st_mode & S_IFMT == S_IFREG, meta.st_flags & UInt32(SF_DATALESS) == 0,
              fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { return fileError }
        guard meta.st_size <= maximumBytes else { return .init(message: "文件超过 64 KB") }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while data.count <= maximumBytes {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { return fileError }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        // Detect concurrent in-place writes and atomic replacements without treating a partial
        // record as a valid reading.
        var end = stat()
        guard lstat(path, &end) == 0, meta.st_dev == end.st_dev, meta.st_ino == end.st_ino,
              data.count == meta.st_size, data.count == end.st_size,
              meta.st_mtimespec.tv_sec == end.st_mtimespec.tv_sec,
              meta.st_mtimespec.tv_nsec == end.st_mtimespec.tv_nsec else {
            return .init(message: "文件已更改，请刷新")
        }
        let modified = Date(timeIntervalSince1970: Double(meta.st_mtimespec.tv_sec)
                            + Double(meta.st_mtimespec.tv_nsec) / 1_000_000_000)
        return decode(data, modified: modified, now: Date())
    }

    static func decode(_ data: Data, modified: Date, now: Date) -> CustomUsageSnapshot {
        guard data.count <= maximumBytes, let input = try? JSONSerialization.jsonObject(with: data) as? DeckJSON
        else { return .init(message: "JSON 格式无效") }
        guard modified <= now.addingTimeInterval(5) else { return .init(message: "文件修改时间异常") }
        guard let numeric = input["remainingPercent"] as? NSNumber,
              CFGetTypeID(numeric) != CFBooleanGetTypeID(), (0...100).contains(numeric.doubleValue)
        else { return .init(message: "缺少有效剩余百分比（0–100）") }

        var reset: Date?
        if let raw = input["resetsAt"] {
            if let seconds = raw as? NSNumber, CFGetTypeID(seconds) != CFBooleanGetTypeID() {
                reset = Date(timeIntervalSince1970: seconds.doubleValue)
            } else if let string = raw as? String {
                let format = ISO8601DateFormatter()
                reset = format.date(from: string)
                if reset == nil {
                    format.formatOptions.insert(.withFractionalSeconds)
                    reset = format.date(from: string)
                }
            }
            guard let reset, (0...4_102_444_800).contains(reset.timeIntervalSince1970) else {
                return .init(message: "重置时间格式错误")
            }
        }
        let today = jsonInteger(input["todayTokens"])
        let week = jsonInteger(input["weekTokens"])
        guard input["todayTokens"] == nil || (today ?? -1) >= 0,
              input["weekTokens"] == nil || (week ?? -1) >= 0 else {
            return .init(message: "Token 须为非负整数")
        }
        return CustomUsageSnapshot(remainingPercent: numeric.doubleValue, resetsAt: reset,
                                   todayTokens: today, weekTokens: week, updatedAt: modified).valid(at: now)
    }
}
