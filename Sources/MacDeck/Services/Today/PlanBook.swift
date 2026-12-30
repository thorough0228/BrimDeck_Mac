import Foundation
import Darwin

struct PlanBook: Codable, Equatable {
    let version: Int
    var zone: String
    var events: [PlanEvent] = []
    var todos: [PlanTodo] = []
    var notes: [String: String] = [:]

    init(calendar: Calendar) {
        version = 1
        zone = calendar.timeZone.identifier
    }

    static func key(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func validDate(_ date: Date) -> Bool {
        date.timeIntervalSinceReferenceDate.isFinite && (-62_135_596_800...253_402_300_799).contains(date.timeIntervalSince1970)
    }

    static func validTitle(_ title: String) -> Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 120
            && !title.contains(where: \.isNewline)
    }

    static func issue(_ item: PlanEvent, calendar: Calendar) -> String? {
        guard validTitle(item.title) else { return "标题须为 1 至 120 个字符" }
        guard item.body.count <= 8000 else { return "正文最多 8000 字" }
        guard validDate(item.start), validDate(item.end), item.end.timeIntervalSince(item.start) >= 60,
              let last = calendar.date(byAdding: .day, value: 366, to: item.start), item.end <= last else {
            return "日程须持续 1 分钟至 366 天"
        }
        if let lead = item.reminderMinutes, !(0...10080).contains(lead) { return "提醒最多提前七天" }
        return nil
    }

    func checked() throws -> Self {
        guard version == 1, let timezone = TimeZone(identifier: zone),
              Set(events.map(\.id)).count == events.count, Set(todos.map(\.id)).count == todos.count else {
            throw PlannerFailure.unreadable
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        guard events.allSatisfy({ Self.issue($0, calendar: calendar) == nil }),
              todos.allSatisfy({ Self.validTitle($0.title) && ($0.day.map(Self.validDate) ?? true) }),
              notes.allSatisfy({ $0.key.count == 10 && $0.value.count <= 8000 }) else {
            throw PlannerFailure.unreadable
        }
        return self
    }

    /// Floating days keep their local calendar date across time-zone changes.
    /// Timed events keep their original instant. Notes already use local date keys.
    mutating func adjust(to calendar: Calendar) {
        guard zone != calendar.timeZone.identifier, let oldZone = TimeZone(identifier: zone) else { return }
        var prior = calendar
        prior.timeZone = oldZone
        func moved(_ day: Date) -> Date {
            calendar.date(from: prior.dateComponents([.year, .month, .day], from: day)) ?? day
        }
        for i in todos.indices { todos[i].day = todos[i].day.map(moved) }
        for i in events.indices where events[i].allDay {
            events[i].start = moved(events[i].start)
            events[i].end = moved(events[i].end)
        }
        zone = calendar.timeZone.identifier
    }
}

enum PlannerFailure: String, Error {
    case unreadable = "计划文件不可读取，已保护原件。请检查后重启"
    case changed = "计划文件已被修改，请重启后再试"
    case write = "未能保存计划，请检查磁盘空间或目录权限"
    case large = "计划文件超过 4 MB，未写入"
}

/// Optimistic compare-and-swap. A failed read never authorizes a later overwrite.
/// Synchronize writers with a sidecar lock because atomic replacement changes the data inode.
struct PlanRepository {
    let file: URL
    private var baseline: Data?
    private static let limit = 4 * 1024 * 1024

    init(file: URL) { self.file = file }

    private func currentBytes() throws -> Data? {
        var info = stat()
        if lstat(file.path, &info) != 0 {
            guard errno == ENOENT else { throw PlannerFailure.unreadable }
            return nil
        }
        guard info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG, info.st_size <= Self.limit else {
            throw PlannerFailure.unreadable
        }
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw PlannerFailure.unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: Self.limit + 1), !bytes.isEmpty,
              bytes.count == info.st_size else { throw PlannerFailure.unreadable }
        return bytes
    }

    mutating func load(calendar: Calendar) throws -> PlanBook {
        guard let bytes = try currentBytes() else {
            baseline = nil
            return PlanBook(calendar: calendar)
        }
        var loaded = try JSONDecoder().decode(PlanBook.self, from: bytes).checked()
        loaded.adjust(to: calendar)
        baseline = bytes
        return loaded
    }

    mutating func commit(_ next: PlanBook) throws {
        let bytes = try JSONEncoder().encode(next)
        guard bytes.count <= Self.limit else { throw PlannerFailure.large }
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o022 == 0 else { throw PlannerFailure.write }
        let lock = open(file.appendingPathExtension("lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw PlannerFailure.write }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw PlannerFailure.changed }
        let scratch = folder.appendingPathComponent(".plan-\(UUID().uuidString)")
        let fd = open(scratch.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw PlannerFailure.write }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close(); unlink(scratch.path) }
        try handle.write(contentsOf: bytes)
        try handle.synchronize()
        guard try currentBytes() == baseline else { throw PlannerFailure.changed }
        guard rename(scratch.path, file.path) == 0 else { throw PlannerFailure.write }
        baseline = bytes
    }
}
