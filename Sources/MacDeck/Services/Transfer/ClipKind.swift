import Foundation

enum ShelfFilter: String, CaseIterable { case all, files, folders, unavailable }

enum ClipKind: String, CaseIterable {
    case text, link, code, color, image

    static func classify(_ payload: ClipPayload) -> ClipKind {
        guard case .text(let text) = payload else { return .image }
        // Classification is cached on the record. Never parse an unbounded URL
        // or mistake a truncated prefix of a long document for a link or color.
        let sample = String(decoding: text.utf8.prefix(4096), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.utf8.count <= 4096 {
            if sample.first == "#", [4, 7, 9].contains(sample.utf8.count),
               sample.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }) { return .color }
            if isLink(sample) { return .link }
        }
        return resemblesCode(sample) ? .code : .text
    }

    private static func isLink(_ value: String) -> Bool {
        let prefix = value.prefix(8).lowercased()
        guard prefix.hasPrefix("http://") || prefix == "https://",
              value.utf8.count <= 2048, !value.contains(where: \.isWhitespace),
              !value.contains("\\"), value.rangeOfCharacter(from: .controlCharacters) == nil,
              let url = URLComponents(string: value), url.url != nil,
              let host = url.host, !host.isEmpty, !host.hasPrefix("."), !host.contains(".."),
              !host.contains(where: \.isWhitespace), (0...65535).contains(url.port ?? 0)
        else { return false }
        return true
    }

    private static func resemblesCode(_ sample: String) -> Bool {
        var total = 0, statements = 0, braces = 0
        for raw in sample.split(whereSeparator: \.isNewline).prefix(32) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            total += 1
            if line == "}" || line == "{" { braces += 1; continue }
            let keyword = line.prefix { $0.isLetter || $0 == "_" }
            let statement: Bool
            switch keyword {
            case "let", "var", "const":
                statement = line.contains("=") && !line.hasSuffix("=")
            case "func", "fn", "function", "def":
                statement = line.contains("(") && line.contains(")")
            case "class", "struct", "enum", "public", "private", "static", "if", "for", "while":
                statement = line.contains("{") || line.hasSuffix(":") && line.contains("(")
            default:
                statement = line.hasPrefix("#include <") || line.hasPrefix("#!/") ||
                    (line.hasSuffix(";") && (line.contains("(") || line.contains("=")))
            }
            if statement { statements += 1 }
        }
        return statements > 0 && (statements + braces) * 2 >= total
    }
}
