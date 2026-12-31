import SwiftUI

enum PlaybackIndicator {
    case unknown, playing, paused

    init(known: Bool, playing: Bool) {
        self = known ? (playing ? .playing : .paused) : .unknown
    }

    var title: String {
        switch self {
        case .unknown: "状态未知"
        case .playing: "播放中"
        case .paused: "已暂停"
        }
    }

    var action: String {
        switch self {
        case .unknown: "播放或暂停"
        case .playing: "暂停"
        case .paused: "播放"
        }
    }

    var symbol: String {
        switch self {
        case .unknown: "playpause.fill"
        case .playing: "pause.fill"
        case .paused: "play.fill"
        }
    }
}

extension MediaModel {
    var playbackIndicator: PlaybackIndicator {
        PlaybackIndicator(known: playbackKnown, playing: isPlaying)
    }

}

struct MusicTransport: View {
    @ObservedObject var music: MediaModel

    private var modeIcon: String {
        let mode = music.playbackMode ?? ""
        if mode.contains("随机") { return "shuffle" }
        if mode.contains("单曲") { return "repeat.1" }
        if mode.contains("顺序") { return "list.number" }
        return "repeat"
    }

    var body: some View {
        VStack(spacing: 0) {
            MusicTimeline(position: music.position, duration: music.duration, enabled: music.canSeek && !music.busy,
                          ratio: music.source == .netease ? music.neteaseProgress : nil,
                          estimate: music.estimatedLyricTime, hint: music.lyricDurationHint, seek: music.seek)
                .id([music.source?.rawValue, music.title, music.artist, music.album])
                .frame(height: 38)
            HStack(spacing: 0) {
                key(modeIcon, music.playbackMode ?? "播放模式不可用", size: 19,
                    enabled: music.canChangeMode, action: music.cycleMode)
                key("backward.end.fill", "上一首", enabled: music.canSkip, action: music.previous)
                key(music.playbackIndicator.symbol, music.playbackIndicator.action,
                    size: 29, enabled: music.canToggle, action: music.togglePlayback)
                    .keyboardShortcut(.space, modifiers: [])
                    .accessibilityValue(music.playbackIndicator.title)
                key("forward.end.fill", "下一首", enabled: music.canSkip, action: music.next)
                key(music.isFavorite ? "heart.fill" : "heart",
                    music.isFavorite ? "取消 MacDeck 本地喜欢" : "标为 MacDeck 本地喜欢，不修改播放器账号",
                    size: 19, enabled: music.canFavorite, tint: music.isFavorite ? Ink.red : .white,
                    action: music.toggleFavorite)
            }
            .padding(.horizontal, 14).frame(height: 52)
            .disabled(music.busy)
        }
    }

    private func key(_ icon: String, _ title: String, size: CGFloat = 21, enabled: Bool, tint: Color = .white,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: .medium))
                .frame(width: 54, height: 42)
        }
        .buttonStyle(PlaybackButton(tint: tint)).disabled(!enabled)
        .help(enabled ? title : "当前来源不支持此操作").accessibilityLabel(title)
        .frame(maxWidth: .infinity)
    }
}

private struct PlaybackButton: ButtonStyle {
    let tint: Color
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
            .foregroundStyle(tint.opacity(enabled ? 1 : 0.38))
            .background(.white.opacity(enabled && hover ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 9))
            .opacity(configuration.isPressed ? 0.54 : 1)
            .onHover { hover = $0 }
    }
}
