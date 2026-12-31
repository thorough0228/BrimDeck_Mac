import SwiftUI

struct MusicTimeline: View {
    let position: Double
    let duration: Double
    let enabled: Bool
    var ratio: Double? = nil
    var estimate: Double? = nil
    var hint: Double? = nil
    let seek: (Double) -> Void

    @GestureState private var scrub: Double?
    private var valid: Bool { duration.isFinite && duration > 0 && position.isFinite && position >= 0 }
    private var interactive: Bool { valid && enabled && ratio == nil }
    @State private var hover = false
    static func percent(_ value: Double?) -> String? {
        guard let value, (0...1).contains(value) else { return nil }
        return String(Int((100 * value).rounded())) + "%"
    }
    private var percent: String? { Self.percent(ratio) }
    private var startTime: String {
        if let estimate, percent != nil { return "≈ " + Self.clock(estimate) }
        return percent ?? Self.clock(valid ? fraction * duration : position)
    }
    private var endTime: String {
        if let hint, percent != nil { return "≈ " + Self.clock(hint) }
        return Self.clock(duration > 0 ? duration : .nan)
    }
    private var fraction: Double {
        if let ratio, percent != nil { return ratio }
        if let scrub, interactive { return scrub }
        return valid ? min(1, position / duration) : 0
    }

    static func progress(_ x: CGFloat, width: CGFloat) -> Double {
        guard width > 10, x.isFinite else { return 0 }
        return min(1, max(0, (x - 5) / (width - 10)))
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds <= 359_999_999 else { return "--:--" }
        let whole = Int(seconds)
        let tail = String(format: whole >= 3600 ? "%02d:%02d" : "%d:%02d", whole / 60 % 60, whole % 60)
        return whole >= 3600 ? "\(whole / 3600):" + tail : tail
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = max(0, proxy.size.width - 10)
                let x = width * fraction
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.17)).frame(width: width, height: 4).padding(.leading, 5)
                    Capsule().fill(MusicTint.orchid.color)
                        .frame(width: x, height: 4).padding(.leading, 5)
                    if interactive && (hover || scrub != nil) {
                        Circle().fill(.white).frame(width: 10, height: 10).offset(x: x)
                    }
                }
                .frame(width: proxy.size.width, height: 22, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).updating($scrub) { value, draft, _ in
                    if interactive { draft = Self.progress(value.location.x, width: proxy.size.width) }
                }.onEnded { value in
                    if interactive { seek(Self.progress(value.location.x, width: proxy.size.width) * duration) }
                })
            }.frame(height: 22)
            HStack {
                Text(startTime)
                Spacer()
                Text(endTime)
            }
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .padding(.horizontal, 5).monospacedDigit().foregroundStyle(Ink.muted)
        }
        .onHover { hover = $0 }
        .focusable(interactive)
        .onKeyPress(.leftArrow) { adjust(-5) }
        .onKeyPress(.rightArrow) { adjust(5) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(interactive ? "播放进度" : "播放进度不可调整")
        .accessibilityValue(startTime + " / " + endTime)
        .accessibilityAdjustableAction { direction in
            _ = adjust(direction == .increment ? 5 : -5)
        }
        .help(interactive ? "拖动定位，方向键调整 5 秒" : "当前无法调整播放进度")
    }

    private func adjust(_ delta: Double) -> KeyPress.Result {
        guard interactive else { return .ignored }
        seek(min(duration, max(0, position + delta)))
        return .handled
    }
}
