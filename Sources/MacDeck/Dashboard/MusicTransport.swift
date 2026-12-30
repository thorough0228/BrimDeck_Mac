import SwiftUI

struct MusicTransport: View {
    @ObservedObject var music: MediaModel
    @ObservedObject var state: DeckState
    let changeSource: () -> Void
    @State private var confirmLevels: MediaSource?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let request = confirmLevels, request == music.source, !music.isDemo {
                permission(request)
            } else {
                VStack(spacing: 4) {
                    header.frame(height: 28)
                    metadata.frame(height: 46)
                    levels.frame(height: 76)
                    MusicTimeline(position: music.position, duration: music.duration,
                                  enabled: music.canSeek && !music.busy, seek: music.seek)
                        .id([music.source?.rawValue, music.title, music.artist, music.album])
                        .frame(height: 40)
                    controls.frame(height: 44)
                }
            }
        }
        .padding(14)
        .frame(width: 278, height: 278)
        .card(tint: Ink.mint)
        .onChange(of: music.source) { _, _ in confirmLevels = nil }
        .onChange(of: music.isDemo) { _, _ in confirmLevels = nil }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "music.note").foregroundStyle(Ink.mint)
            Text(music.isDemo ? "演示" : music.source?.title ?? "")
                .fontWeight(.semibold)
            Text(music.isPlaying ? "播放中" : music.title.isEmpty ? "未播放" : "已暂停")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(music.isPlaying ? Ink.mint : Ink.muted)
            Spacer(minLength: 0)
            if !music.isDemo {
                Button(action: changeSource) {
                    Label("换源", systemImage: "arrow.left.arrow.right")
                        .padding(.horizontal, 6).frame(height: 26)
                }
                .buttonStyle(DeckButtonStyle())
                .disabled(music.busy)
                GlyphButton(icon: "power", title: "断开播放来源") { music.disconnect() }
            }
        }.lineLimit(1)
    }

    private var metadata: some View {
        let subtitle = [music.artist, music.album].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        return VStack(alignment: .leading, spacing: 3) {
            Text(music.title.isEmpty ? "暂无曲目" : music.title)
                .font(.system(size: 19, weight: .bold))
                .truncationMode(.middle)
                .help(music.title)
            Text(subtitle.isEmpty ? (music.title.isEmpty ? "请在来源播放器中选择曲目" : "未提供艺人信息") : subtitle)
                .font(.system(size: 12)).foregroundStyle(Ink.muted)
                .help(subtitle)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var controls: some View {
        HStack(spacing: 18) {
            skip(previous: true)
            Button { music.togglePlayback() } label: {
                Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .offset(x: music.isPlaying ? 0 : 1)
                    .foregroundStyle(Ink.backdrop)
                    .frame(width: 42, height: 42)
                    .background(Ink.mint, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(music.isPlaying ? "暂停" : "播放")
            .help(music.isPlaying ? "暂停" : "播放")
            .keyboardShortcut(.space, modifiers: [])
            skip(previous: false)
        }
        .disabled(music.busy || music.title.isEmpty)
    }

    private func skip(previous: Bool) -> some View {
        let label = previous ? "上一首" : "下一首"
        return Button {
            if previous { music.previous() } else { music.next() }
        } label: {
            Image(systemName: previous ? "backward.end.fill" : "forward.end.fill")
                .font(.system(size: 16)).frame(width: 36, height: 36)
        }
        .buttonStyle(DeckButtonStyle())
        .disabled(!music.canSkip)
        .accessibilityLabel(label)
        .help(music.canSkip ? label : "当前来源无法切换曲目")
    }

    private var levels: some View {
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                Text("音量历史").fontWeight(.medium)
                if music.isDemo { Text("模拟").foregroundStyle(Ink.amber) }
                Spacer()
                Button {
                    if !music.levelsEnabled, !music.isDemo, let source = music.source, source != .local {
                        confirmLevels = source
                    } else {
                        music.setLevelsEnabled(!music.levelsEnabled)
                    }
                } label: {
                    Text(music.levelsEnabled ? "关闭" : "开启")
                        .padding(.horizontal, 8).frame(height: 23)
                }
                .buttonStyle(DeckButtonStyle(tint: Ink.mint, active: music.levelsEnabled))
                .disabled(music.busy || (!music.levelsEnabled && music.source != .local && !music.isPlaying))
                .help(!music.isPlaying && music.source != .local && !music.levelsEnabled ? "请先播放，再开启音量历史" : music.levelStatus)
                .accessibilityLabel(music.levelsEnabled ? "关闭音量历史" : "开启音量历史")
            }
            Group {
                if state.expanded && music.isPlaying && music.levelsEnabled && !music.levelHistory.isEmpty && !reduceMotion {
                    LevelBars(history: music.levelHistory)
                } else {
                    Text(levelMessage)
                        .lineLimit(3).minimumScaleFactor(0.85)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .frame(height: 44)
            .help(music.levelStatus)
        }
        .font(.system(size: 11))
        .foregroundStyle(Ink.muted)
    }

    private var levelMessage: String {
        if reduceMotion && music.levelsEnabled && !music.levelHistory.isEmpty {
            return "已按系统设置减少动态效果"
        }
        if music.levelsEnabled && music.isPlaying && music.levelHistory.isEmpty {
            return "等待电平数据"
        }
        return music.levelStatus
    }

    private func permission(_ source: MediaSource) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "waveform").foregroundStyle(Ink.mint).font(.system(size: 24))
            Text("开启 \(source.title) 音量历史？")
                .font(.system(size: 15, weight: .semibold))
            Text("需要系统音频录制权限。仅采集所选播放器的电平，离开音乐页后停止采集。拒绝授权仍可控制播放。")
                .foregroundStyle(Ink.muted).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button { confirmLevels = nil } label: {
                    Text("取消").padding(.horizontal, 12).frame(height: 30)
                }.buttonStyle(DeckButtonStyle())
                Spacer()
                Button {
                    confirmLevels = nil
                    guard source == music.source, !music.isDemo else { return }
                    state.pinned = true
                    music.setLevelsEnabled(true)
                } label: {
                    Text("继续开启").padding(.horizontal, 14).frame(height: 30)
                }
                .buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
                .disabled(music.busy || music.levelsEnabled || !music.isPlaying)
            }
        }
    }
}

/// Each slot keeps its identity as history moves left. SwiftUI interpolates only
/// changed scales for one sampling interval, without a timer or layout animation.
struct LevelBars: View {
    let history: [Double]

    func scale(at slot: Int) -> Double? {
        let index = history.count - 40 + slot
        guard history.indices.contains(index), history[index].isFinite else { return nil }
        return max(2.0 / 44, sqrt(min(1, max(0, history[index]))))
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<40, id: \.self) { slot in
                ZStack {
                    if let scale = scale(at: slot) {
                        Capsule()
                            .fill(Ink.mint.opacity(0.42 + 0.58 * Double(slot) / 39))
                            .frame(width: 4)
                            .scaleEffect(x: 1, y: scale)
                            .animation(.linear(duration: 0.10), value: scale)
                    }
                }.frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("音量历史，左侧较早，右侧最近")
    }
}
