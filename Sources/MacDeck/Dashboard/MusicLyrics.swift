import SwiftUI

struct MusicLyrics: View {
    @ObservedObject var music: MediaModel
    @ObservedObject var appearance: MusicAppearance
    @ObservedObject var state: DeckState
    @Binding var panel: MusicPanel
    let choose: () -> Void
    let settings: () -> Void
    @State private var reading = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var sync: Bool { music.lyricsTimed && (music.position >= 0 || music.estimatedLyricTime != nil) }
    private var samples: [Double] { appearance.style.frequency ? music.spectrum : music.levelHistory }
    private var animated: Bool {
        state.expanded && !reduceMotion && music.levelsEnabled && !samples.isEmpty &&
        (music.isPlaying || !music.playbackKnown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Group {
                if music.lyrics.isEmpty {
                    empty
                } else if !sync || reading {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(music.lyrics.indices, id: \.self) { index in
                                line(index, active: sync && index == music.lyricIndex, full: true)
                            }
                        }.padding(.trailing, 14).padding(.vertical, 4)
                    }.id(music.title)
                        .padding(.trailing, animated ? CGFloat(appearance.style.length * 6 + 5) : 0)
                } else {
                    synchronized
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                if animated {
                    Button(action: settings) {
                        LevelBars(history: samples, count: appearance.style.length, frequency: appearance.style.frequency,
                                  tint: appearance.style.tint.color)
                            .frame(height: 21).padding(.vertical, 4)
                    }.buttonStyle(.plain).help(music.levelStatus)
                }
            }
            if !music.isDemo && (!music.lyrics.isEmpty || music.source == .netease) { tools }
        }
        .padding(.leading, 27).padding(.trailing, 6).padding(.vertical, 8)
        .frame(width: 567 - appearance.style.infoWidth, height: 226)
        .onChange(of: music.title) { _, _ in reading = false }
        .onChange(of: music.lyrics) { _, _ in reading = false }
    }

    private var tools: some View {
        HStack(spacing: 4) {
            if music.source == .netease {
                let active = music.readingNeteaseWindow
                Button {
                    if active { music.setNeteaseWindowReading(false) }
                    else {
                        state.forInteraction()
                        panel = .readWindow
                    }
                } label: {
                    Label(active ? "停止识别" : "识别网易云窗口", systemImage: active ? "stop.circle.fill" : "macwindow")
                        .padding(.horizontal, 7).frame(height: 27)
                }.buttonStyle(DeckButtonStyle(tint: active ? Ink.red : MusicTint.orchid.color, active: true))
                    .disabled(!active && (!music.canReadNeteaseWindow || music.busy))
                    .help(active ? "停止识别并清除结果" : "仅支持 macOS 15.2 起的网易云迷你窗口")
            }
            if !music.lyrics.isEmpty {
                if sync {
                    Button { reading.toggle() } label: {
                        Text(reading ? "回到同步" : "查看全文").padding(.horizontal, 5).frame(height: 26)
                    }.buttonStyle(DeckButtonStyle())
                } else { Text(music.lyricsTimed ? "无时间轴" : "纯文本").foregroundStyle(Ink.muted) }
                Spacer(minLength: 0)
                GlyphButton(icon: "folder", title: "重新导入歌词", action: choose).disabled(music.busy)
                GlyphButton(icon: "trash", title: "清除当前歌词") { music.clearLyrics() }.disabled(music.busy)
            }
        }.lineLimit(1).font(.system(size: 11.5)).frame(height: 28)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 10) {
            if music.title.isEmpty {
                if music.source == .netease {
                    Text(music.readingNeteaseWindow ? "等待迷你窗口提供信息" : "网易云音乐控制")
                        .font(.system(size: 17, weight: .semibold))
                    Text(music.readingNeteaseWindow ? "请保持迷你窗口可见。识别到曲名后可导入歌词。" :
                         music.canReadNeteaseWindow ? "可选用迷你窗口识别曲名、歌手和封面。仅控制播放无需共享窗口。" :
                         "窗口识别需要 macOS 15.2 或更高版本和已连接的迷你播放器。")
                        .foregroundStyle(Ink.muted)
                    if music.canReadNeteaseWindow {
                        Text("提供进度且 LRC 含 [length:mm:ss] 时可估算同步。").foregroundStyle(Ink.muted)
                    }
                } else {
                    Text("请先在播放器中选择曲目").foregroundStyle(Ink.muted)
                }
            } else {
                Text("为这首歌添加歌词").font(.system(size: 17, weight: .semibold))
                Text(music.source == .netease && music.position < 0 ? "有进度比例且 LRC 含 [length:mm:ss] 时可估算同步，否则可滚动阅读。" : music.position >= 0 ? "LRC 按时间同步，TXT 可滚动阅读。" : "当前来源未提供时间，导入后可滚动阅读。")
                    .foregroundStyle(Ink.muted)
                Button(action: choose) {
                    Label("导入本机歌词", systemImage: "folder")
                        .padding(.horizontal, 10).frame(height: 30)
                }.buttonStyle(DeckButtonStyle(tint: MusicTint.orchid.color, active: true))
                    .disabled(music.isDemo || music.busy)
            }
        }.lineSpacing(3).font(.system(size: 13)).padding(.trailing, 12)
    }

    private var synchronized: some View {
        let current = music.lyricIndex
        let long = current.map { music.lyrics.indices.contains($0) && music.lyrics[$0].count > 14 } ?? false
        let count = long ? 5 : 6
        let start = Self.firstLine(current: current, total: music.lyrics.count, count: count)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<count, id: \.self) { offset in
                let index = start + offset
                if music.lyrics.indices.contains(index) {
                    line(index, active: index == current, full: false)
                        .padding(.trailing, offset == 0 && animated ? CGFloat(appearance.style.length * 6 + 8) : 0)
                        .frame(height: index == current ? (long ? 66 : 37) : 28)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    static func firstLine(current: Int?, total: Int, count: Int) -> Int {
        max(0, min((current ?? 0) - 2, total - count))
    }

    @ViewBuilder private func line(_ index: Int, active: Bool, full: Bool) -> some View {
        let text = music.lyrics[index]
        let label = Text(verbatim: text)
            .font(.system(size: active ? 18 : 14.5, weight: active ? .semibold : .regular))
            .foregroundStyle(active ? MusicTint.orchid.color : Color.white.opacity(contrast == .increased ? 0.86 : 0.58))
            .lineLimit(full ? nil : active ? 3 : 1).minimumScaleFactor(active ? 0.85 : 1).fixedSize(horizontal: false, vertical: full)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .accessibilityAddTraits(active ? .isSelected : []).help(text)
        if music.canSeek && sync && !text.isEmpty {
            Button { music.seekToLyric(index) } label: { label }
                .buttonStyle(.plain).disabled(music.busy).accessibilityHint("跳到这一行")
        } else { label }
    }
}

struct LevelBars: View {
    let history: [Double]
    var count = 40
    var frequency = false
    var tint = MusicTint.orchid.color

    func scale(at slot: Int) -> Double? {
        guard slot >= 0, slot < count, !history.isEmpty else { return nil }
        let value: Double
        if frequency {
            let lower = slot * history.count / count
            let upper = max(lower + 1, (slot + 1) * history.count / count)
            guard let peak = history[lower..<upper].filter(\.isFinite).max() else { return nil }
            value = peak
        } else {
            let index = history.count - count + slot
            guard history.indices.contains(index), history[index].isFinite else { return nil }
            value = history[index]
        }
        return max(2.0 / 44, sqrt(min(1, max(0, value))))
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<count, id: \.self) { slot in
                if let scale = scale(at: slot) {
                    Capsule().fill(tint).frame(width: 3)
                        .scaleEffect(x: 1, y: scale)
                        .animation(.linear(duration: 0.10), value: scale)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(frequency ? "频谱，从低频到高频" : "音量历史，从早到晚")
    }
}
