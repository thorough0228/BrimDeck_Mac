import SwiftUI
import UniformTypeIdentifiers

extension MediaSource {
    var playerName: String {
        switch self {
        case .local: "本地音频"
        case .music: "音乐 App"
        default: title
        }
    }

    var permissionHint: String {
        switch self {
        case .local: "选择文件，支持多选"
        case .netease: "需允许辅助功能"
        default: "需允许自动化"
        }
    }

    var icon: String {
        switch self {
        case .local: "folder.fill"
        case .netease: "opticaldisc"
        case .music: "music.note"
        case .spotify: "hifispeaker.fill"
        }
    }

    var tint: Color {
        switch self {
        case .local: Ink.mint
        case .netease: Ink.red
        case .music: Ink.apricot
        case .spotify: Ink.purple
        }
    }
}

struct MusicHeader: View {
    @ObservedObject var music: MediaModel
    @ObservedObject var appearance: MusicAppearance
    @ObservedObject var state: DeckState
    @Binding var panel: MusicPanel

    var body: some View {
        HStack(spacing: 2) {
            if state.expanded {
                TimelineView(.everyMinute) { context in
                    Text(DeckClock.time(context.date)).monospacedDigit().foregroundStyle(Ink.muted)
                }.frame(width: 50)
            }
            Spacer(minLength: 0)
            if music.isDemo {
                Label("演示数据", systemImage: "speaker.slash").foregroundStyle(Ink.amber)
            } else if let source = music.source {
                Button {
                    state.forInteraction()
                    panel = panel == .sources ? .player : .sources
                } label: {
                    HStack(spacing: 5) {
                        if appearance.style.isPinned(source) { Image(systemName: "lock.fill").font(.caption) }
                        Text(source.playerName)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                    }.padding(.horizontal, 6).frame(height: 28)
                }
                .buttonStyle(DeckButtonStyle(active: panel == .sources))
                .help("切换或断开播放器").accessibilityLabel("切换来源，当前为" + source.playerName)
            }
            if music.readingNeteaseWindow && panel != .player {
                GlyphButton(icon: "stop.circle.fill", title: "停止识别网易云窗口") {
                    music.setNeteaseWindowReading(false)
                }
            }
            GlyphButton(icon: "slider.horizontal.3", title: "音乐设置与手势", active: panel == .preferences) {
                state.forInteraction()
                panel = panel == .preferences ? .player : .preferences
            }
        }
        .padding(.leading, 3).lineLimit(1)
    }
}

struct MusicPage: View {
    @ObservedObject var music: MediaModel
    @ObservedObject var appearance: MusicAppearance
    @ObservedObject var state: DeckState
    @Binding var panel: MusicPanel
    @State private var changedDuringImport = false
    @State private var permissionSource: MediaSource?
    @State private var managing = false

    private var track: [String] {
        [music.source?.rawValue ?? "", music.title, music.artist, music.album]
    }

    var body: some View {
        Group {
            if panel == .readWindow && music.source == .netease && !music.isDemo {
                windowConsent
            } else if panel == .preferences {
                MusicPreferences(music: music, appearance: appearance, panel: $panel) {
                    permissionSource = music.source
                    panel = .authorize
                }
            } else if panel == .authorize, permissionSource == music.source, let request = permissionSource {
                permission(request)
            } else if music.source == nil || panel == .sources {
                sources
            } else {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        MusicRecord(music: music, appearance: appearance, state: state, switchSource: cycleSource)
                            .frame(width: appearance.style.infoWidth)
                        Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 178)
                        MusicLyrics(music: music, appearance: appearance, state: state, panel: $panel) {
                            chooseFile(lyrics: true)
                        } settings: {
                            state.forInteraction()
                            panel = .preferences
                        }
                        .frame(width: 567 - appearance.style.infoWidth)
                    }.frame(height: 226)
                    MusicTransport(music: music).frame(height: 90)
                }
                .overlay(alignment: .top) {
                    if changedDuringImport || !music.status.isEmpty {
                        Button { changedDuringImport = false } label: {
                            Text(changedDuringImport ? "曲目已变更，请重新导入" : music.status)
                                .lineLimit(2).padding(7).background(Ink.surface, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .foregroundStyle(Ink.amber).help(music.status)
                        .allowsHitTesting(changedDuringImport)
                    }
                }
            }
        }
        .frame(width: 568, height: 316)
        .onChange(of: music.source) { _, _ in reset() }
        .onChange(of: music.isDemo) { _, _ in reset() }
        .onChange(of: state.expanded) { _, active in if !active { reset() } }
        .onChange(of: panel) { _, newPanel in
            managing = false
            if newPanel != .authorize { permissionSource = nil }
        }
        .onChange(of: music.busy, initial: true) { _, busy in
            if !busy, !music.isDemo, let source = music.source { appearance.remember(source) }
        }
    }

    private func reset() {
        changedDuringImport = false
        managing = false
        panel = .player
        permissionSource = nil
    }

    private func cycleSource(_ step: Int) {
        guard !music.isDemo, !music.busy, let source = music.source else { return }
        state.forInteraction()
        if let next = appearance.style.next(after: source, direction: step, connected: appearance.connected) {
            music.connect(next)
        } else {
            panel = .sources
        }
    }

    private var sources: some View {
        let choices = managing ? MusicStyle.order : appearance.style.ordered
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(managing ? "管理播放来源" : "选择播放来源")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                if let source = music.source {
                    Button {
                        appearance.forget(source)
                        music.disconnect()
                    } label: {
                        Label("断开", systemImage: "power").padding(.horizontal, 8).frame(height: 28)
                    }.buttonStyle(DeckButtonStyle(tint: Ink.red))
                    GlyphButton(icon: "chevron.left", title: "返回播放") { reset() }
                }
                Button { managing.toggle() } label: {
                    Text(managing ? "完成" : "管理来源").padding(.horizontal, 10).frame(height: 28)
                }.buttonStyle(DeckButtonStyle(tint: MusicTint.orchid.color, active: managing))
            }.frame(height: 32)
            ForEach(choices) { source in sourceRow(source) }
            if choices.isEmpty {
                Text("所有来源均已忽略，点「管理来源」恢复。").foregroundStyle(Ink.muted)
                    .frame(maxHeight: .infinity)
            }
            Spacer(minLength: 0)
            Group {
                if managing {
                    Text("固定后排在首位并锁定滑动切源。忽略后隐藏入口，可在这里恢复。")
                } else if !music.status.isEmpty && music.source == nil {
                    Label(music.status, systemImage: "exclamationmark.circle").foregroundStyle(Ink.amber)
                } else {
                    Label("请先打开对应播放器。连接时不采集音频，选择本地文件后将直接播放。", systemImage: "info.circle")
                }
            }.font(.system(size: 11.5)).foregroundStyle(Ink.muted)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).lineLimit(2)
        }.padding(.horizontal, 10).padding(.vertical, 4)
    }

    private func sourceRow(_ source: MediaSource) -> some View {
        let ignored = appearance.style.isIgnored(source)
        let locked = appearance.style.isPinned(source)
        let current = source == music.source
        return HStack(spacing: 6) {
            Button {
                guard !music.isDemo, !music.busy, !ignored else { return }
                state.forInteraction()
                if source == .local { chooseFile(lyrics: false) }
                else {
                    reset()
                    if !current { music.connect(source) }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: source.icon).foregroundStyle(source.tint)
                        .font(.system(size: 17)).frame(width: 34, height: 34)
                        .background(source.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                    Text(source.playerName).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    if locked { Image(systemName: "pin.fill").foregroundStyle(MusicTint.orchid.color) }
                    Spacer()
                    Text(current && source != .local ? "当前来源" : ignored ? "已忽略" : source.permissionHint)
                        .foregroundStyle(Ink.muted).font(.system(size: 11.5))
                    if !managing { Image(systemName: "chevron.right").font(.caption) }
                }.padding(.horizontal, 12).frame(height: 49).contentShape(Rectangle())
            }.buttonStyle(DeckButtonStyle()).disabled(managing || ignored || music.isDemo || music.busy)
            if managing {
                GlyphButton(icon: locked ? "pin.fill" : "pin", title: (locked ? "取消固定" : "固定") + source.playerName,
                            active: locked) { appearance.style.pin(source) }
                GlyphButton(icon: ignored ? "eye.slash" : "eye", title: (ignored ? "恢复" : "忽略") + source.playerName,
                            active: ignored) {
                    appearance.style.ignore(source)
                    appearance.forget(source)
                }.disabled(current).help(current ? "先断开当前来源再忽略" : ignored ? "恢复来源" : "忽略来源")
                    .padding(.trailing, 10)
            }
        }.background(.white.opacity(0.066), in: RoundedRectangle(cornerRadius: 12))
    }

    private var windowConsent: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label("识别网易云音乐迷你窗口", systemImage: "macwindow")
                .font(.system(size: 17, weight: .semibold))
            Text("先在网易云音乐中选「窗口 → 切换至迷你模式」，再在系统选择器中只选约 334 × 50 点的迷你窗口。")
                .fontWeight(.medium)
            Text("仅在本机识别曲名、歌手、专辑、封面和可确认的播放进度，不保存或上传截图。关闭所有音乐页、切换来源或停止共享后会停止识别并清除结果。")
                .foregroundStyle(Ink.muted)
            Text("需要 macOS 15.2 或更高版本。使用完整窗口或取消选择时，仍可通过菜单控制播放。")
                .foregroundStyle(Ink.muted)
            HStack {
                Button("取消") { panel = .player }.buttonStyle(.bordered)
                Spacer()
                Button("同意并选择迷你窗口") {
                    guard state.expanded, state.page == .music, music.source == .netease,
                          !music.isDemo, music.canReadNeteaseWindow else { return }
                    state.forInteraction()
                    panel = .player
                    music.setNeteaseWindowReading(true)
                }.buttonStyle(.borderedProminent)
                    .disabled(music.busy || !music.canReadNeteaseWindow || music.readingNeteaseWindow)
            }
        }.lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            .padding(20).frame(width: 464).card(tint: MusicTint.orchid.color)
    }

    private func permission(_ source: MediaSource) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "waveform").font(.title).foregroundStyle(MusicTint.orchid.color)
            Text("开启 \(source.title) 音频动效？").font(.headline)
            Text("需要系统音频录制权限。仅分析所选播放器的音量与频谱，离开音乐页后停止采集。拒绝授权仍可控制播放。")
                .foregroundStyle(Ink.muted).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("取消") { panel = .preferences }.buttonStyle(.bordered)
                Spacer()
                Button("继续开启") {
                    guard state.expanded, music.source == source, !music.isDemo else { return }
                    state.forInteraction()
                    panel = .preferences
                    music.setLevelsEnabled(true)
                }.buttonStyle(.borderedProminent)
                    .disabled(music.busy || music.levelsEnabled || !music.isPlaying)
            }
        }.padding(28).frame(width: 420).card(tint: MusicTint.orchid.color)
    }

    private func chooseFile(lyrics: Bool) {
        guard !music.isDemo, !music.busy else { return }
        state.pinned = true
        let panel = NSOpenPanel()
        panel.title = lyrics ? "导入当前曲目的歌词" : "选择音频文件"
        panel.prompt = lyrics ? "导入" : "打开"
        panel.allowsMultipleSelection = !lyrics
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = lyrics ? ["lrc", "txt"].compactMap { UTType(filenameExtension: $0) } : [.audio]
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        changedDuringImport = false
        let original = track
        NSApp.activate()
        guard panel.runModal() == .OK, !music.isDemo, !music.busy, state.expanded else { return }
        if lyrics, let file = panel.url {
            guard original == track else {
                changedDuringImport = true
                return
            }
            music.importLyrics(file)
        } else if !lyrics {
            reset()
            music.loadFiles(panel.urls)
        }
    }
}
