import Foundation

extension MediaChecks {
    /// Explicit opt-in only. This uses A's actual AVAudioPlayer path with all-zero PCM.
    static func checkSilentLocal(_ root: URL) async throws {
        let tracks = ["first.wav", "second.wav"].map { root.appendingPathComponent($0) }
        let rate = 16000, count = 8 * rate * 2
        var bytes = Data("RIFF".utf8)
        func word<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
        }
        word(UInt32(36 + count))
        bytes.append(Data("WAVEfmt ".utf8))
        word(UInt32(16))
        word(UInt16(1))
        word(UInt16(1))
        word(UInt32(rate))
        word(UInt32(rate * 2))
        word(UInt16(2))
        word(UInt16(16))
        bytes.append(Data("data".utf8))
        word(UInt32(count))
        bytes.append(Data(repeating: 0, count: count))
        for url in tracks { try bytes.write(to: url) }
        let text = root.appendingPathComponent("cue.lrc")
        try Data("[00:00.00]窗前\n[00:00.65]小路\n[00:03]花园".utf8).write(to: text)
        let model = MediaModel()
        defer { model.stop() }
        model.setVisible(true)
        model.loadFiles(tracks)
        try await waitUntil { model.isPlaying && model.position > 0 }
        precondition(model.title == "first" && abs(model.duration - 8) < 0.05)
        model.importLyrics(text)
        try await waitUntil { model.lyricIndex == 1 }
        model.togglePlayback()
        precondition(!model.isPlaying)
        model.seek(4)
        precondition(model.lyricIndex == 2 && abs(model.position - 4) < 0.05)
        model.togglePlayback()
        try await waitUntil { model.position > 4.1 }
        model.next()
        precondition(model.title == "second" && model.isPlaying && model.lyrics.isEmpty && model.lyricIndex == nil)
        model.disconnect()
        precondition(model.source == nil && !model.isPlaying)
        print("PASS · opt-in silent WAV through LocalAudioPlayer and MediaModel, pause, seek, lyrics and skip")
    }
}
