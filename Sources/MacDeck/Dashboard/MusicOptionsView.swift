import SwiftUI

struct MusicPreferences: View {
    @ObservedObject var music: MediaModel
    @ObservedObject var appearance: MusicAppearance
    @Binding var panel: MusicPanel
    let authorize: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var levelInfo: String {
        if music.source == nil { return "连接播放来源后可开启动效" }
        if reduceMotion { return "已按系统设置减少动态效果" }
        if music.levelsEnabled && !music.isDemo && (music.isPlaying || !music.playbackKnown) {
            if appearance.style.frequency {
                return music.spectrum.isEmpty ? "暂无频谱数据" : "频谱 · 从左至右由低频到高频"
            }
            if !music.levelHistory.isEmpty { return "音量历史 · 从左至右由早到晚" }
        }
        return music.levelStatus
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("音乐设置").font(.system(size: 17, weight: .semibold))
                Spacer()
                Button { panel = .player } label: {
                    Text("完成").padding(.horizontal, 12).frame(height: 28)
                }.buttonStyle(DeckButtonStyle(tint: MusicTint.orchid.color, active: true))
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("音频动效").font(.headline)
                        Spacer()
                        Button {
                            if !music.levelsEnabled && music.source != .local && !music.isDemo { authorize() }
                            else { music.setLevelsEnabled(!music.levelsEnabled) }
                        } label: {
                            Text(music.levelsEnabled ? "关闭" : "开启")
                                .padding(.horizontal, 12).frame(height: 26)
                        }.buttonStyle(DeckButtonStyle(tint: MusicTint.orchid.color, active: music.levelsEnabled))
                            .disabled(music.source == nil || music.busy)
                    }
                    selection("显示", [false, true], $appearance.style.frequency) { $0 ? "频谱" : "音量历史" }
                    selection("长度", [5, 9, 13], $appearance.style.length) { String($0) }
                    HStack(spacing: 12) {
                        Text("颜色").foregroundStyle(Ink.muted)
                        ForEach(MusicTint.allCases, id: \.self) { color in
                            Button { appearance.style.tint = color } label: {
                                Circle().fill(color.color).frame(width: 18, height: 18).padding(3)
                                    .overlay(Circle().stroke(.white.opacity(appearance.style.tint == color ? 1 : 0)))
                            }.accessibilityLabel(color.rawValue).help(color.rawValue)
                                .accessibilityAddTraits(appearance.style.tint == color ? .isSelected : [])
                        }
                    }
                    Text(levelInfo).font(.system(size: 11.5)).foregroundStyle(Ink.muted)
                        .lineLimit(3).help(levelInfo)
                }.padding(14).frame(width: 278, height: 226, alignment: .topLeading).card(tint: appearance.style.tint.color)
                VStack(alignment: .leading, spacing: 7) {
                    Text("封面背景").font(.headline)
                    selection("展开", CoverEffect.allCases, $appearance.style.expanded) { $0.rawValue }
                    selection("收起", CoverEffect.allCases, $appearance.style.compact) { $0.rawValue }
                    selection("左栏", [32, 36, 40], $appearance.style.share) { String($0) + "%" }
                    Toggle("拖动与双指滑动", isOn: $appearance.style.gestures).toggleStyle(DeckSwitch())
                    Text("横滑封面切歌，横滑文字切换已连接的外部播放器。上下滑动仅调节支持的播放器音量。")
                        .foregroundStyle(Ink.muted).font(.system(size: 11.5)).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(14).frame(width: 278, height: 226, alignment: .topLeading).card(tint: Ink.purple)
            }
            HStack(spacing: 8) {
                if music.canAdjustVolume {
                    GlyphButton(icon: "speaker.minus", title: "调低播放器音量") { music.adjustVolume(up: false) }
                    Text(music.source == .local ? "本地音量 \(Int((music.localVolume * 100).rounded()))%" : "播放器音量")
                    GlyphButton(icon: "speaker.plus", title: "调高播放器音量") { music.adjustVolume(up: true) }
                    Spacer()
                }
                Text("仅使用实际封面，缺失时保持黑底。").foregroundStyle(Ink.muted)
            }.disabled(music.busy).frame(height: 28)
        }
    }

    private func selection<T: Hashable>(_ heading: String, _ items: [T], _ value: Binding<T>,
                                         _ text: @escaping (T) -> String) -> some View {
        HStack(spacing: 6) {
            Text(heading).foregroundStyle(Ink.muted)
            ForEach(items, id: \.self) { item in
                let current = value.wrappedValue == item
                Button { value.wrappedValue = item } label: {
                    Text(text(item)).frame(maxWidth: .infinity).frame(height: 27)
                }.buttonStyle(DeckButtonStyle(tint: current ? MusicTint.orchid.color : .white, active: current))
                    .accessibilityLabel(heading + "，" + text(item))
                    .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
    }
}

@MainActor enum MusicPageChecks {
    static func run() -> [String] {
        var errors: [String] = []
        if MusicSwipe.resolve(x: -42, y: 5, cover: true) != .track(1)
            || MusicSwipe.resolve(x: 52, y: 2, cover: false) != .source(-1)
            || MusicSwipe.resolve(x: -4, y: -44, cover: false) != .volume(true)
            || MusicSwipe.resolve(x: 42, y: 40, cover: true) != nil
            || MusicSwipe.resolve(x: 12, y: 5, cover: false) != nil {
            errors.append("音乐手势未区分方向、动作区或阈值")
        }
        var trace = SwipeTrace(cover: true)
        trace.add(x: -80, y: 1)
        trace.add(x: 40, y: 3)
        if trace.result != nil || MusicLyrics.firstLine(current: 6, total: 7, count: 6) != 1 ||
            MusicLyrics.firstLine(current: 2, total: 4, count: 6) != 0 {
            errors.append("折返误触或歌词前后行计算异常")
        }
        var style = MusicStyle()
        let connected: Set<MediaSource> = [.local, .netease, .spotify]
        if style.next(after: .netease, direction: 1, connected: connected) != .spotify ||
            style.next(after: .local, direction: -1, connected: connected) != nil {
            errors.append("滑动切源越过已连接范围")
        }
        style.pin(.spotify)
        if style.ordered.first != .spotify || style.next(after: .spotify, direction: 1, connected: connected) != nil {
            errors.append("固定播放来源失效")
        }
        style.ignore(.spotify)
        if style.pinned != nil || style.ordered.contains(.spotify) ||
            style.next(after: .netease, direction: 1, connected: connected) != nil {
            errors.append("忽略来源仍可被选中")
        }
        style.pin(.spotify)
        if style.isIgnored(.spotify) { errors.append("恢复播放来源失效") }
        let bands = LevelBars(history: [0, 0, 0.25, 1], count: 2, frequency: true)
        if bands.scale(at: 0) != 2.0 / 44 || bands.scale(at: 1) != 1 ||
            MusicTimeline.percent(.nan) != nil || MusicTimeline.percent(0) != "0%" ||
            MusicTimeline.percent(0.638) != "64%" || MusicTimeline.percent(1.01) != nil {
            errors.append("频谱或只读进度换算异常")
        }
        return errors
    }
}
