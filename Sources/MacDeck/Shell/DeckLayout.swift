import AppKit

enum DeckStyle: String, CaseIterable {
    case automatic = "跟随屏幕"
    case capsule = "胶囊"
    case line = "细线"
}

enum HoverSpeed: Int, CaseIterable {
    case fast = 100, normal = 200, deliberate = 400

    var title: String {
        switch self {
        case .fast: "快速"
        case .normal: "标准"
        case .deliberate: "舒缓"
        }
    }
}

enum DisplayPolicy: String, CaseIterable {
    case primary, pointer, all

    var title: String {
        switch self {
        case .primary: "主屏"
        case .pointer: "跟随指针所在屏"
        case .all: "全部显示器"
        }
    }

    static func stored(_ value: String?, legacyAll: Bool) -> Self {
        value.flatMap(Self.init(rawValue:)) ?? (legacyAll ? .all : .primary)
    }

    func indices(in frames: [CGRect], pointer: CGPoint) -> [Int] {
        guard !frames.isEmpty else { return [] }
        switch self {
        case .primary: return [0]
        case .pointer: return [frames.firstIndex { $0.contains(pointer) } ?? 0]
        case .all: return Array(frames.indices)
        }
    }
}

/// All coordinates are in AppKit screen points, including on displays to the left of the main one.
struct DeckLayout: Equatable {
    static let dashboard = CGSize(width: 600, height: 388)
    static let compact = CGSize(width: 156, height: 32)
    let compactRect: CGRect
    let detailRect: CGRect
    let gap: CGFloat
    let isLine: Bool

    @MainActor
    init(screen: NSScreen, style: DeckStyle) {
        self.init(frame: screen.frame, visible: screen.visibleFrame,
                  inset: screen.safeAreaInsets.top, left: screen.auxiliaryTopLeftArea ?? .zero,
                  right: screen.auxiliaryTopRightArea ?? .zero, style: style)
    }

    init(frame: CGRect, visible: CGRect, inset: CGFloat = 0, left: CGRect = .zero,
         right: CGRect = .zero, style: DeckStyle) {
        let cutout = right.minX - left.maxX
        let notch = style == .automatic && inset >= 24 && cutout > 0
            && left.width >= 90 && right.width >= 90 && left.maxX < frame.midX && right.minX > frame.midX
            && left.maxX >= frame.minX + 80 && right.minX <= frame.maxX - 80
        let center = notch ? (left.maxX + right.minX) / 2 : frame.midX
        let top = min(frame.maxY - inset, visible.maxY)
        gap = notch ? ceil(cutout) + 4 : 0
        isLine = style == .line
        let size = isLine ? CGSize(width: 64, height: 6)
            : CGSize(width: Self.compact.width + gap, height: notch ? min(40, inset) : Self.compact.height)
        compactRect = CGRect(x: round(center - size.width / 2),
                             y: (notch ? frame.maxY : top - 5) - size.height,
                             width: size.width, height: size.height)
        let scale = min(1, (visible.width - 16) / Self.dashboard.width,
                        (top - visible.minY - 14) / Self.dashboard.height)
        let width = max(1, floor(Self.dashboard.width * scale))
        let height = max(1, floor(Self.dashboard.height * scale))
        let origin = min(max(round(center - width / 2), visible.minX + 8), visible.maxX - width - 8)
        detailRect = CGRect(x: origin, y: top - 6 - height, width: width, height: height)
    }

    /// Move the top edge only by the safe-area offset. Never leave a full-sized invisible window.
    func frame(at progress: CGFloat) -> CGRect {
        if progress <= 0 { return compactRect }
        if progress >= 1 { return detailRect }
        func blend(_ a: CGFloat, _ b: CGFloat) -> CGFloat { round(a + (b - a) * progress) }
        let width = blend(compactRect.width, detailRect.width)
        let height = blend(compactRect.height, detailRect.height)
        let top = blend(compactRect.maxY, detailRect.maxY)
        return CGRect(x: blend(compactRect.minX, detailRect.minX), y: top - height,
                      width: width, height: height)
    }

    func insideCompact(_ point: CGPoint) -> Bool {
        guard compactRect.contains(point) else { return false }
        let radius = min(16, compactRect.height / 2)
        if gap > 0 && point.y >= compactRect.minY + radius { return true }
        let dx = max(0, abs(point.x - compactRect.midX) - compactRect.width / 2 + radius)
        let dy = max(0, abs(point.y - compactRect.midY) - compactRect.height / 2 + radius)
        return dx * dx + dy * dy <= radius * radius
    }

    /// The 78 pt content wings flank the physical cutout. A line, the gap and
    /// transparent capsule corners do not advertise a destination.
    func compactRightSide(at point: CGPoint) -> Bool? {
        guard !isLine, insideCompact(point) else { return nil }
        if point.x < compactRect.midX - gap / 2 { return false }
        if point.x >= compactRect.midX + gap / 2 { return true }
        return nil
    }

    // The user may pause over the original hover target before travelling into the panel.
    func insideHoverPath(_ point: CGPoint) -> Bool {
        detailRect.insetBy(dx: -3, dy: -3).contains(point)
            || compactRect.union(CGRect(x: compactRect.minX, y: detailRect.maxY - 1,
                                        width: compactRect.width, height: 1))
                .insetBy(dx: -2, dy: -2).contains(point)
    }
}

/// Interruption starts at the last displayed fraction, even when toggled several times per frame.
struct DeckTransition {
    let start: CGFloat
    let end: CGFloat
    let duration: TimeInterval

    init(from start: CGFloat, expanding: Bool, reduceMotion: Bool) {
        self.start = start
        end = expanding ? 1 : 0
        duration = reduceMotion ? 0 : abs(end - start) * (expanding ? 0.20 : 0.145)
    }

    func progress(after elapsed: TimeInterval) -> CGFloat {
        guard elapsed < duration else { return end }
        let remaining = 1 - max(0, elapsed) / duration
        return start + (end - start) * (1 - remaining * remaining)
    }
}
