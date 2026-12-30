import AppKit

@MainActor
protocol TransferPasteboard: AnyObject {
    var changeCount: Int { get }
    var access: BoardAccess { get }
    func capture() throws -> ClipPayload?
    func write(_ payload: ClipPayload) -> Bool
    func writeFiles(_ urls: [URL]) -> Bool
}

extension TransferBoard: TransferPasteboard {}

enum TransferPolicy {
    static let maxRecords = 50
    static let maxTextBytes = 256 * 1024
    static let maxImageBytes = 8 * 1024 * 1024
    static let maxTotalBytes = 16 * 1024 * 1024
    static let maxFiles = 64

    // A foreground application is a best-effort signal, not proof of pasteboard ownership.
    private static let protectedIDs = [
        "com.apple.passwords", "com.apple.keychainaccess", "com.apple.passwordsmenubarextra",
        "com.agilebits", "com.1password",
        "com.bitwarden", "com.lastpass", "com.dashlane", "com.keepersecurity", "com.callpod.keeper",
        "org.keepassxc", "com.keepassx", "com.strongbox", "com.markmcguill.strongbox",
        "in.sinew.enpass", "com.enpass", "com.protonpass", "me.proton.pass", "com.robform"
    ]

    static func excludes(_ source: String?, custom: [String]) -> Bool {
        guard let source, !source.isEmpty else { return true }
        let app = source.lowercased()
        return (protectedIDs + custom).contains { app == $0 || app.hasPrefix($0 + ".") }
    }

    static func bundleID(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard value.utf8.count <= 255, parts.count >= 2,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy {
                  $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
              } }) else { return nil }
        return value
    }

    static func size(_ value: ClipPayload) -> Int {
        switch value {
        case .text(let text): return text.utf8.count
        case .png(let data): return data.count
        }
    }

    static func preview(_ value: ClipPayload) -> String? {
        switch value {
        case .text(let text):
            guard text.utf8.count <= maxTextBytes, !text.contains("\0") else { return nil }
            let sample = text.drop(while: \.isWhitespace).prefix(160)
            guard !sample.isEmpty else { return nil }
            return sample.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        case .png(let data):
            guard data.count <= maxImageBytes, data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return nil }
            return "PNG 图片"
        }
    }

    /// Build the next snapshot first. An over-budget item cannot displace favorites
    /// or cause partial eviction when there is no room for it.
    static func inserting(_ payload: ClipPayload, into records: [ClipRecord], at now: Date) -> [ClipRecord]? {
        guard let label = preview(payload) else { return nil }
        var next = records
        let old = next.firstIndex { $0.payload == payload }.map { next.remove(at: $0) }
        let item = ClipRecord(id: old?.id ?? UUID(), payload: payload, createdAt: now,
                              favorite: old?.favorite ?? false, preview: label)
        var bytes = next.reduce(size(payload)) { $0 + size($1.payload) }
        while next.count >= maxRecords || bytes > maxTotalBytes {
            guard let index = next.lastIndex(where: { !$0.favorite }) else { return nil }
            bytes -= size(next.remove(at: index).payload)
        }
        next.insert(item, at: 0)
        return next
    }
}
