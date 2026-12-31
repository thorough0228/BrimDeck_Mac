import Foundation
import Darwin

/// Per-track, in-memory lyrics. A timed blank line releases the highlight.
struct LyricSheet {
    enum Failure: Error { case invalid, tooLarge, unreadable }
    private static let byteLimit = 256 * 1024
    private static let lineLimit = 4096
    let lines: [String]
    private let times: [Double]
    let durationHint: Double?
    var timed: Bool { !times.isEmpty }
    func cue(at index: Int) -> Double? {
        guard times.indices.contains(index), !lines[index].isEmpty else { return nil }
        return max(0, times[index])
    }

    static func read(_ url: URL) throws -> Self {
        guard url.isFileURL, (url.host ?? "").isEmpty, ["lrc", "txt"].contains(url.pathExtension.lowercased())
        else { throw Failure.invalid }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.unreadable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Failure.invalid }
        guard info.st_size <= byteLimit else { throw Failure.tooLarge }
        guard let data = try file.read(upToCount: byteLimit + 1), !data.isEmpty else { throw Failure.invalid }
        guard data.count <= byteLimit else { throw Failure.tooLarge }
        let decoded: String?
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            decoded = String(data: data, encoding: .utf16)
        } else {
            let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb)
        }
        guard let decoded else { throw Failure.invalid }
        return try Self(decoded)
    }

    init(_ text: String) throws {
        guard text.utf8.count <= 3 * Self.byteLimit else { throw Failure.tooLarge }
        guard !text.unicodeScalars.contains(where: {
            ($0.value < 32 && ![9, 10, 13].contains($0.value)) || $0.value == 127 || $0.value == 0xfffd
        }) else { throw Failure.invalid }
        let input = text.drop(while: { $0 == "\u{feff}" }).split(whereSeparator: \.isNewline)
        guard input.count <= Self.lineLimit else { throw Failure.tooLarge }
        var plain = [String]()
        var entries: [(Double, String)] = []
        var offset = 0.0
        var length: Double?
        var invalidLength = false
        for raw in input {
            guard raw.utf8.count <= 4096 else { throw Failure.tooLarge }
            var rest = raw.trimmingCharacters(in: .whitespaces)
            var stamps = [Double]()
            while rest.first == "[", let end = rest.firstIndex(of: "]") {
                let tag = String(rest[rest.index(after: rest.startIndex)..<end]).lowercased()
                if tag.hasPrefix("offset:") {
                    guard let value = Int(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)),
                          (-86_400_000...86_400_000).contains(value) else { throw Failure.invalid }
                    offset = Double(value) / 1000
                } else if tag.first?.isNumber == true && tag.contains(":") {
                    guard let seconds = Self.timestamp(tag) else { throw Failure.invalid }
                    stamps.append(seconds)
                } else if tag.hasPrefix("length:") {
                    let value = String(tag.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                    let fields = value.split(separator: ":", omittingEmptySubsequences: false)
                    if fields.count == 2, fields[1].prefix(while: \.isNumber).count == 2,
                       let seconds = Self.timestamp(value), seconds > 0, length == nil || length == seconds {
                        length = seconds
                    } else {
                        invalidLength = true
                    }
                } else if !["ar:", "ti:", "al:", "by:", "re:", "ve:", "au:", "id:"].contains(where: tag.hasPrefix) {
                    break
                }
                rest = String(rest[rest.index(after: end)...]).trimmingCharacters(in: .whitespaces)
            }
            guard rest.count <= 1024, entries.count + stamps.count <= Self.lineLimit else { throw Failure.tooLarge }
            if stamps.isEmpty {
                if !rest.isEmpty { plain.append(rest) }
            } else {
                entries.append(contentsOf: stamps.map { ($0, rest) })
            }
        }
        if entries.isEmpty {
            guard !plain.isEmpty else { throw Failure.invalid }
            lines = plain
            times = []
            durationHint = nil
        } else {
            guard entries.contains(where: { !$0.1.isEmpty }) else { throw Failure.invalid }
            entries.sort { $0.0 < $1.0 }
            lines = entries.map { $0.1 }
            // LRC offset adjusts the playback clock. Positive values advance the cue.
            times = entries.map { (($0.0 - offset) * 1000).rounded() / 1000 }
            durationHint = !invalidLength && (length ?? 0) >= (times.last ?? 0) ? length : nil
        }
    }

    private static func timestamp(_ tag: String) -> Double? {
        let parts = tag.split(omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == "." })
        guard (2...3).contains(parts.count), tag.firstIndex(of: ":") == tag.firstIndex(where: { !$0.isNumber }),
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let minutes = Int(parts[0]), minutes < 1440,
              let seconds = Int(parts[1]), seconds < 60 else { return nil }
        let base = Double(minutes * 60 + seconds)
        guard parts.count == 3 else { return base }
        guard parts[2].count <= 3, let fraction = Double("0." + parts[2]) else { return nil }
        return base + fraction
    }

    func index(at position: Double) -> Int? {
        guard position.isFinite && position >= 0 else { return nil }
        var lower = 0, upper = times.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if times[mid] <= position { lower = mid + 1 } else { upper = mid }
        }
        return lower > 0 && !lines[lower - 1].isEmpty ? lower - 1 : nil
    }
}

/// Imported text lives only in this playback session. A title alone is never a cache key.
struct SessionLyrics {
    private struct Entry {
        let key: String
        let sheet: LyricSheet
        let expiry: Date
    }
    private var entries: [Entry] = []
    var nextExpiry: Date? { entries.map(\.expiry).min() }

    mutating func expire(at now: Date) { entries.removeAll { $0.expiry <= now } }

    mutating func put(_ sheet: LyricSheet?, for key: String?, now: Date) {
        guard let key else { return }
        expire(at: now)
        entries.removeAll { $0.key == key }
        guard let sheet else { return }
        if entries.count >= 8 { entries.removeFirst() }
        entries.append(Entry(key: key, sheet: sheet, expiry: now.addingTimeInterval(1800)))
    }

    mutating func lookup(_ key: String?, now: Date) -> LyricSheet? {
        expire(at: now)
        return entries.first { $0.key == key }?.sheet
    }

    @MainActor static func fileKey(_ url: URL) -> String? {
        guard let properties = try? FileManager.default.attributesOfItem(atPath: url.path),
              properties[.type] as? FileAttributeType == .typeRegular,
              let device = properties[.systemNumber] as? NSNumber,
              let inode = properties[.systemFileNumber] as? NSNumber,
              let modified = properties[.modificationDate] as? Date,
              let size = properties[.size] as? NSNumber else { return nil }
        return MusicFavorites.id(["file", device.stringValue, inode.stringValue,
                                  String(modified.timeIntervalSince1970), size.stringValue])
    }
}
