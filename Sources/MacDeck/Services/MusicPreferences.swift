import CryptoKit
import Foundation

/// Only on-device digests reach defaults. Tests and previews never open the live store.
@MainActor
final class MusicFavorites {
    static let key = "music.likedTracks.v1"
    private let load: () -> [String]
    private let save: ([String]) -> Void
    private lazy var values = Array(load().suffix(2048)).filter {
        $0.utf8.count == 64 && $0.allSatisfy(\.isHexDigit)
    }

    init(load: @escaping () -> [String] = { [] }, save: @escaping ([String]) -> Void = { _ in }) {
        self.load = load
        self.save = save
    }

    static func localPreferences() -> MusicFavorites {
        MusicFavorites(load: { UserDefaults.standard.stringArray(forKey: key) ?? [] },
                       save: { UserDefaults.standard.set($0, forKey: key) })
    }

    static func id(_ components: [String]) -> String {
        // Length prefixes distinguish metadata that itself contains delimiters.
        let data = components.map { String($0.utf8.count) + ":" + $0 }.joined()
        return SHA256.hash(data: Data(data.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func contains(_ id: String) -> Bool { values.contains(id) }

    func toggle(_ id: String) -> Bool {
        if values.contains(id) { values.removeAll { $0 == id } }
        else {
            if values.count >= 2048 { values.removeFirst() }
            values.append(id)
        }
        save(values)
        return values.contains(id)
    }
}

enum QueueMode: String, CaseIterable {
    case ordered = "顺序播放", loop = "列表循环", single = "单曲循环", shuffle = "随机播放"

    var next: QueueMode {
        switch self {
        case .ordered: return .loop
        case .loop: return .single
        case .single: return .shuffle
        case .shuffle: return .ordered
        }
    }
}

/// Keep a bounded back stack, and play the remainder of a shuffled deck before refilling.
struct ShuffleQueue {
    private var history: [Int] = []
    private var upcoming: [Int] = []
    mutating func move(from current: Int, count: Int, backwards: Bool) -> Int {
        guard count > 1 else { return current }
        if backwards, let previous = history.popLast() {
            upcoming.append(current)
            return previous
        }
        if upcoming.isEmpty {
            upcoming = (0..<count).filter { $0 != current }.shuffled()
        }
        history.append(current)
        if history.count > count { history.removeFirst() }
        return upcoming.removeLast()
    }
}
