import SwiftUI

enum MusicSwipe: Equatable {
    case track(Int), source(Int), volume(Bool)

    static func resolve(x: CGFloat, y: CGFloat, cover: Bool) -> Self? {
        guard x.isFinite, y.isFinite else { return nil }
        if abs(x) >= 36, abs(x) > abs(y) * 1.55 {
            return cover ? .track(x < 0 ? 1 : -1) : .source(x < 0 ? 1 : -1)
        }
        if abs(y) >= 36, abs(y) > abs(x) * 1.55 { return .volume(y < 0) }
        return nil
    }
}

struct SwipeTrace {
    let cover: Bool
    private var displacement = CGPoint.zero
    private var distance: CGFloat = 0

    init(cover: Bool) { self.cover = cover }

    mutating func add(x: CGFloat, y: CGFloat) {
        displacement.x += x
        displacement.y += y
        distance += hypot(x, y)
    }

    var result: MusicSwipe? {
        guard distance > 0, hypot(displacement.x, displacement.y) / distance >= 0.82 else { return nil }
        return MusicSwipe.resolve(x: displacement.x, y: displacement.y, cover: cover)
    }
}

/// The hit area ends at the vertical divider. A wheel gesture fires once, never on momentum.
private struct RecordGestures: NSViewRepresentable {
    let action: (MusicSwipe) -> Void
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.action = action }

    final class Surface: NSView {
        var action: ((MusicSwipe) -> Void)?
        private var lastPoint: CGPoint?
        private var drag: SwipeTrace?
        private var swipe: SwipeTrace?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            lastPoint = point
            drag = SwipeTrace(cover: point.y < 128)
        }
        override func mouseDragged(with event: NSEvent) {
            guard let lastPoint else { return }
            let point = convert(event.locationInWindow, from: nil)
            drag?.add(x: point.x - lastPoint.x, y: point.y - lastPoint.y)
            self.lastPoint = point
        }
        override func mouseUp(with event: NSEvent) {
            mouseDragged(with: event)
            let result = drag?.result
            lastPoint = nil
            drag = nil
            if let result { action?(result) }
        }
        override func scrollWheel(with event: NSEvent) {
            guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty,
                  event.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty,
                  !event.phase.contains(.cancelled) else {
                swipe = nil
                return
            }
            if event.phase.contains(.began) {
                swipe = SwipeTrace(cover: convert(event.locationInWindow, from: nil).y < 128)
            }
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            swipe?.add(x: event.scrollingDeltaX * sign, y: event.scrollingDeltaY * sign)
            if event.phase.contains(.ended) {
                let result = swipe?.result
                swipe = nil
                if let result { action?(result) }
            }
        }
    }
}

struct MusicRecord: View {
    @ObservedObject var music: MediaModel
    @ObservedObject var appearance: MusicAppearance
    @ObservedObject var state: DeckState
    let switchSource: (Int) -> Void
    @State private var feedback: String?
    @State private var fade: Task<Void, Never>?

    private var title: String {
        if !music.title.isEmpty { return music.title }
        return music.busy && !music.canToggle ? "正在连接…" : music.source?.playerName ?? "暂无曲目"
    }

    var body: some View {
        VStack(spacing: 0) {
            CoverArt(image: appearance.artwork, demo: music.isDemo)
                .frame(width: 112, height: 112).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.14)))
                .accessibilityHidden(true)
            Text(verbatim: title).font(.system(size: 22, weight: .semibold)).minimumScaleFactor(0.76)
                .padding(.top, 14)
            Text(verbatim: music.title.isEmpty ? music.playbackIndicator.title : music.artist.isEmpty ? "艺人未知" : music.artist)
                .font(.system(size: 15.5)).foregroundStyle(.white.opacity(0.73)).padding(.top, 5)
            Text(verbatim: music.title.isEmpty ? "未提供曲目信息" : music.album.isEmpty ? "专辑未知" : music.album)
                .font(.system(size: 14.5)).foregroundStyle(Ink.muted.opacity(0.78)).padding(.top, 4)
        }
        .lineLimit(1).truncationMode(.middle).frame(width: appearance.style.infoWidth - 14, height: 226)
        .overlay {
            if appearance.style.gestures, state.sheetHost != nil {
                RecordGestures(action: gesture)
                    .help(([title, music.artist, music.album].filter { !$0.isEmpty }.joined(separator: " · "))
                          + "\n横滑封面切歌，横滑文字切源" + (music.canAdjustVolume ? "，上下滑动调整播放器音量" : ""))
            }
        }
        .overlay {
            if let feedback {
                Text(feedback).font(.caption).padding(8).background(.black.opacity(0.90), in: Capsule())
                    .allowsHitTesting(false)
            }
        }
        .onDisappear { fade?.cancel() }
        .onChange(of: state.expanded) { _, _ in fade?.cancel(); feedback = nil }
    }

    private func gesture(_ action: MusicSwipe) {
        guard state.expanded, state.page == .music, !music.busy, appearance.style.gestures else { return }
        switch action {
        case .track(let step):
            guard music.canSkip else { return notify("暂不支持切歌") }
            if step < 0 { music.previous() } else { music.next() }
        case .source(let step):
            guard appearance.style.pinned == nil else { return notify("来源已固定") }
            switchSource(step)
        case .volume(let up):
            guard music.canAdjustVolume, !music.isDemo else { return notify("播放器音量不可调") }
            music.adjustVolume(up: up)
            if music.source == .local {
                notify("本地音量 \(Int((music.localVolume * 100).rounded()))%")
            } else { notify(up ? "调高播放器音量" : "调低播放器音量") }
        }
    }

    private func notify(_ text: String) {
        fade?.cancel()
        feedback = text
        fade = Task {
            try? await Task.sleep(for: .milliseconds(1100))
            if !Task.isCancelled { feedback = nil }
        }
    }
}
