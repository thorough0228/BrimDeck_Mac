import Combine
import ImageIO
import SwiftUI

enum MusicPanel { case player, sources, preferences, authorize, readWindow }
enum CoverEffect: String, CaseIterable, Codable {
    case off = "无", blur = "虚化", glow = "辉光"
}
enum MusicTint: String, CaseIterable, Codable {
    case orchid = "粉紫", mint = "薄荷", sky = "晴蓝", amber = "暖橙"
    var color: Color {
        switch self {
        case .orchid: Color(red: 0.87, green: 0.55, blue: 0.81)
        case .mint: Ink.mint
        case .sky: Ink.blue
        case .amber: Ink.apricot
        }
    }
}

struct MusicStyle: Codable, Equatable {
    var expanded = CoverEffect.off
    var compact = CoverEffect.off
    var tint = MusicTint.orchid
    var frequency = false
    var length = 5
    var gestures = true
    var share = 36
    var infoWidth: CGFloat { (568 * CGFloat(share) / 100).rounded() }
    private(set) var pinned: String?
    private(set) var ignored = Set<String>()

    static let order: [MediaSource] = [.local, .netease, .music, .spotify]

    func isPinned(_ source: MediaSource) -> Bool { pinned == source.rawValue }
    func isIgnored(_ source: MediaSource) -> Bool { ignored.contains(source.rawValue) }

    mutating func pin(_ source: MediaSource) {
        ignored.remove(source.rawValue)
        pinned = isPinned(source) ? nil : source.rawValue
    }

    mutating func ignore(_ source: MediaSource) {
        if isPinned(source) { pinned = nil }
        if !ignored.insert(source.rawValue).inserted { ignored.remove(source.rawValue) }
    }

    var ordered: [MediaSource] {
        Self.order.filter(isPinned) + Self.order.filter { !isPinned($0) && !isIgnored($0) }
    }

    func next(after source: MediaSource, direction: Int, connected: Set<MediaSource>) -> MediaSource? {
        guard pinned == nil, source != .local else { return nil }
        let options = ordered.filter { $0 != .local && connected.contains($0) }
        guard options.count > 1, let index = options.firstIndex(of: source) else { return nil }
        return options[(index + options.count + (direction < 0 ? -1 : 1)) % options.count]
    }
}

@MainActor final class MusicAppearance: ObservableObject {
    private static let key = "MacDeck.music.appearance.v1"
    private var store: UserDefaults?
    private var preview = false
    private var artworkSubscription: AnyCancellable?
    private var decode: Task<Void, Never>?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var connected = Set<MediaSource>()
    @Published var style = MusicStyle() {
        didSet {
            guard !preview, let store, oldValue != style, let data = try? JSONEncoder().encode(style) else { return }
            store.set(data, forKey: Self.key)
        }
    }

    init(music: MediaModel) {
        artworkSubscription = music.$artworkData.removeDuplicates().sink { [weak self] bytes in
            self?.updateArt(bytes)
        }
    }

    func configure(demo: Bool, store: UserDefaults?) {
        self.store = nil
        preview = demo
        connected.removeAll()
        style = MusicStyle()
        if !demo, let store {
            if let data = store.data(forKey: Self.key), var value = try? JSONDecoder().decode(MusicStyle.self, from: data) {
                if ![5, 9, 13].contains(value.length) { value.length = 5 }
                if ![32, 36, 40].contains(value.share) { value.share = 36 }
                style = value
            }
            self.store = store
        }
    }

    func remember(_ source: MediaSource) {
        if !preview, source != .local, !connected.contains(source) { connected.insert(source) }
    }

    func forget(_ source: MediaSource) {
        connected.remove(source)
    }

    private func updateArt(_ data: Data?) {
        decode?.cancel()
        if artwork != nil { artwork = nil }
        guard let data else { return }
        decode = Task { [weak self] in
            let thumbnail = await Task.detached(priority: .userInitiated) {
                Self.thumbnail(data)
            }.value
            guard !Task.isCancelled, let thumbnail else { return }
            self?.artwork = NSImage(cgImage: thumbnail, size: .zero)
        }
    }

    nonisolated static func thumbnail(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 320,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}

struct MusicBackdrop: View {
    @ObservedObject var appearance: MusicAppearance
    let compact: Bool
    let demo: Bool

    var body: some View {
        let effect = compact ? appearance.style.compact : appearance.style.expanded
        ZStack {
            Color.black
            if effect != .off && (demo || appearance.artwork != nil) {
                GeometryReader { geo in
                    CoverArt(image: appearance.artwork, demo: demo)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(1.18)
                        .blur(radius: compact ? 8 : effect == .blur ? 24 : 54)
                        .mask {
                            if effect == .glow {
                                RadialGradient(colors: [.white, .clear], center: .leading,
                                               startRadius: 1, endRadius: geo.size.width * 0.92)
                            } else { Color.white }
                        }
                        .opacity(compact ? 0.26 : effect == .blur ? 0.27 : 0.50)
                }.clipped()
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct CoverArt: View {
    let image: NSImage?
    let demo: Bool

    var body: some View {
        if demo {
            // A self-contained illustration for the silent preview only.
            Canvas { context, size in
                let w = size.width, h = size.height
                let sky = Gradient(colors: [Color(red: 0.09, green: 0.11, blue: 0.32),
                                             Color(red: 0.58, green: 0.37, blue: 0.68),
                                             Color(red: 1, green: 0.68, blue: 0.48)])
                context.fill(Path(CGRect(origin: .zero, size: size)),
                             with: .linearGradient(sky, startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.76)))
                for n in 1...23 {
                    let star = CGRect(x: CGFloat(n * 79 % 107) / 107 * w, y: CGFloat(n * n * 5 % 53) / 112 * h,
                                      width: w * 0.008, height: w * 0.008)
                    context.fill(Path(ellipseIn: star), with: .color(.white.opacity(0.6)))
                }
                context.fill(Path(ellipseIn: CGRect(x: w * 0.55, y: h * 0.28, width: w * 0.25, height: h * 0.25)),
                             with: .color(Color(red: 1, green: 0.90, blue: 0.71)))
                for i in 0..<4 {
                    var ridge = Path()
                    ridge.move(to: CGPoint(x: 0, y: h))
                    for n in 0...50 {
                        let x = CGFloat(n) / 50
                        let y = 0.56 + CGFloat(i) * 0.10 + sin(x * 6 + CGFloat(i) * 3.6) * 0.09
                        ridge.addLine(to: CGPoint(x: x * w, y: (y + 0.016 * sin(x * 21 + CGFloat(i))) * h))
                    }
                    ridge.addLine(to: CGPoint(x: w, y: h))
                    context.fill(ridge, with: .color(Color(red: 0.17, green: 0.13, blue: 0.37).opacity(0.32 + Double(i) * 0.20)))
                }
            }
        } else if let image {
            Image(nsImage: image).resizable().scaledToFill().clipped()
        } else {
            ZStack {
                LinearGradient(colors: [Color(red: 0.22, green: 0.18, blue: 0.30), Color(white: 0.075)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                ForEach(0..<4, id: \.self) { index in
                    Circle().stroke(.white.opacity(0.07), lineWidth: 1).padding(CGFloat(8 + index * 5))
                }
                Image(systemName: "music.note").font(.system(size: 33, weight: .medium))
                    .foregroundStyle(MusicTint.orchid.color)
            }
        }
    }
}
