import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MusicPage: View {
    @ObservedObject var music: MediaModel
    @ObservedObject var state: DeckState
    @State private var choosingSource = false
    @State private var changedDuringImport = false

    private var track: [String] {
        [music.source?.rawValue ?? "", music.title, music.artist, music.album]
    }

    var body: some View {
        if music.source == nil || choosingSource {
            sources
                .onChange(of: music.isDemo) { _, _ in choosingSource = false }
                .onChange(of: music.source) { _, _ in choosingSource = false }
        } else {
            HStack(spacing: 12) {
                MusicTransport(music: music, state: state) {
                    choosingSource = true
                }
                MusicLyrics(music: music) { chooseFile(lyrics: true) }
            }
            .overlay(alignment: .bottomTrailing) {
                if changedDuringImport {
                    Button { changedDuringImport = false } label: {
                        Label("曲目已变更，请重新导入", systemImage: "xmark.circle")
                            .padding(9).background(Ink.surface, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(DeckButtonStyle(tint: Ink.amber, active: true)).padding(8)
                }
            }
            .onChange(of: music.source) { _, _ in changedDuringImport = false }
        }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(music.source == nil ? "选择播放来源" : "切换播放来源")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                if music.source != nil {
                    Button { choosingSource = false } label: {
                        Label("返回播放", systemImage: "chevron.left")
                            .padding(.horizontal, 9).frame(height: 28)
                    }.buttonStyle(DeckButtonStyle())
                }
            }.frame(height: 28)
            HStack(spacing: 10) {
                sourceButton(.local, "folder.fill", "选择音频文件", "可多选 · 打开后播放", Ink.mint)
                sourceButton(.music, "music.note", "音乐 App", "连接已打开的 App", Ink.apricot)
                sourceButton(.spotify, "hifispeaker.fill", "Spotify", "连接已打开的 App", Ink.purple)
            }
            .disabled(music.busy)
            if music.status.isEmpty || choosingSource {
                Label("控制其他播放器需允许“自动化”。仅在你开启音量历史时，才会请求采集该播放器的音频。",
                      systemImage: "hand.raised")
                    .foregroundStyle(Ink.muted)
            } else {
                Label(music.status, systemImage: music.busy ? "hourglass" : "exclamationmark.circle")
                    .foregroundStyle(music.busy ? Ink.muted : Ink.amber).help(music.status)
            }
        }
        .lineSpacing(2)
        .padding(18)
        .frame(width: 568, height: 278)
        .card(tint: Ink.purple)
    }

    private func sourceButton(_ source: MediaSource, _ icon: String, _ name: String,
                              _ hint: String, _ tint: Color) -> some View {
        Button {
            guard !music.isDemo else { return }
            if source == .local {
                chooseFile(lyrics: false)
            } else {
                state.pinned = true
                choosingSource = false
                music.connect(source)
            }
        } label: {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 23, weight: .medium)).frame(height: 32)
                Text(name).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text(hint).font(.system(size: 11.5)).foregroundStyle(Ink.muted)
            }
            .frame(maxWidth: .infinity).frame(height: 128)
        }
        .buttonStyle(DeckButtonStyle(tint: tint, active: true))
        .disabled(music.isDemo)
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
            choosingSource = false
            music.loadFiles(panel.urls)
        }
    }
}

struct MusicFooter: View {
    @ObservedObject var music: MediaModel
    let demo: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            content
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var content: some View {
        if music.isDemo {
            Label("模拟播放 · 不输出声音", systemImage: "speaker.slash")
            Spacer()
            Text("音量历史 · 从左到右")
        } else if music.source == nil {
            Label("歌词仅从本机文件导入", systemImage: "text.alignleft")
            Spacer()
            Button(action: demo) {
                Label("体验演示", systemImage: "play.circle")
                    .padding(.horizontal, 8).frame(height: 26)
            }.buttonStyle(DeckButtonStyle(tint: Ink.mint, active: true))
        } else {
            let status = music.busy ? "正在处理…" : music.status
            Label(status.isEmpty ? "音量历史 · 从左到右显示电平随时间的变化" : status,
                  systemImage: status.isEmpty ? "waveform" : "info.circle")
                .foregroundStyle(status.isEmpty ? Ink.muted : Ink.amber)
                .help(status.isEmpty ? "从左到右为时间顺序，不代表频率分布。" : status)
        }
    }
}
