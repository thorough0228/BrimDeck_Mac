import SwiftUI

struct MusicLyrics: View {
    @ObservedObject var music: MediaModel
    let choose: () -> Void
    @State private var reading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "text.quote").foregroundStyle(Ink.purple)
                Text("歌词").font(.system(size: 14, weight: .semibold))
                if !music.lyrics.isEmpty {
                    if music.lyricsTimed {
                        Button { reading.toggle() } label: {
                            Text(reading ? "回到同步" : "查看全文")
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 7).frame(height: 24)
                        }.buttonStyle(DeckButtonStyle(tint: Ink.purple, active: true))
                    } else {
                        Text("纯文本").font(.system(size: 11)).foregroundStyle(Ink.muted)
                    }
                    Spacer()
                    if !music.isDemo {
                        GlyphButton(icon: "folder", title: "重新导入歌词", action: choose)
                            .disabled(music.busy)
                        GlyphButton(icon: "trash", title: "清除当前歌词") {
                            music.clearLyrics()
                            reading = false
                        }.disabled(music.busy)
                    }
                } else {
                    Spacer()
                }
            }
            .frame(height: 28)
            Group {
                if music.lyrics.isEmpty {
                    empty
                } else if !music.lyricsTimed || reading {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(music.lyrics.indices, id: \.self) { index in
                                Text(verbatim: music.lyrics[index])
                                    .font(.system(size: 13)).lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(.trailing, 12).padding(.vertical, 5)
                    }
                    .id(music.title)
                } else {
                    synchronized
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(14)
        .frame(width: 278, height: 278)
        .card(tint: Ink.purple)
        .onChange(of: music.title) { _, _ in reading = false }
        .onChange(of: music.lyrics) { _, _ in reading = false }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "text.badge.plus").font(.system(size: 24)).foregroundStyle(Ink.purple)
            Text(music.title.isEmpty ? "选定曲目后可导入歌词" : "为这首歌添加歌词")
                .font(.system(size: 14, weight: .medium))
            Text("LRC 按时间同步，TXT 可滚动阅读。\n仅在当前曲目中显示。")
                .foregroundStyle(Ink.muted).font(.system(size: 11.5))
                .multilineTextAlignment(.center).lineSpacing(3)
            if !music.isDemo {
                Button(action: choose) {
                    Label("导入歌词", systemImage: "folder")
                        .padding(.horizontal, 12).frame(height: 30)
                }
                .buttonStyle(DeckButtonStyle(tint: Ink.purple, active: true))
                .disabled(music.title.isEmpty || music.busy)
            }
        }
    }

    @ViewBuilder
    private var synchronized: some View {
        if let current = music.lyricIndex, music.lyrics.indices.contains(current) {
            VStack(spacing: 0) {
                ForEach(-2...2, id: \.self) { offset in
                    let index = current + offset
                    let active = offset == 0
                    let text = music.lyrics.indices.contains(index) ? music.lyrics[index] : ""
                    Text(verbatim: text)
                        .font(.system(size: active ? 16 : 12.5, weight: active ? .semibold : .regular))
                        .lineLimit(active ? 3 : 1)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(active ? Ink.purple : Ink.muted)
                        .opacity(abs(offset) == 2 ? 0.76 : 1)
                        .padding(.horizontal, 5)
                        .frame(maxWidth: .infinity)
                        .frame(height: active ? 70 : 34)
                        .background(Ink.purple.opacity(active ? 0.095 : 0), in: RoundedRectangle(cornerRadius: 11))
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityHidden(text.isEmpty)
                        .help(text)
                }
            }
        } else {
            Label("等待同步歌词", systemImage: "clock")
                .foregroundStyle(Ink.muted)
        }
    }
}
