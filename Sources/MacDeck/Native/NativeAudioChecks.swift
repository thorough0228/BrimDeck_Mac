import CoreAudio
import CoreVideo
import Foundation

@MainActor
enum NativeAudioChecks {
    static func selfTest() -> [String] {
        var errors = checkNeteaseControls() + checkSpectrum() + checkMiniRegions()
        let tap = PlayerLevelTap()
        // Invalid targets must fail before any process lookup or Core Audio operation.
        for pid in [0, -1, getpid()] {
            do {
                try tap.start(pid: pid)
                errors.append("Invalid process accepted")
            } catch {}
        }
        tap.stop()
        tap.stop()
        if tap.level() != nil || !tap.spectrum().isEmpty { errors.append("Stopped tap reported a level") }

        var power = AudioPower()
        power.add(decibels: .nan)
        if power.rms != nil { errors.append("Bad meter reading became silence") }
        power.add(decibels: -160)
        power.add(decibels: -.infinity)
        if power.rms != 0 { errors.append("Silent meter") }
        power = AudioPower()
        power.add(decibels: -20)
        if abs((power.rms ?? -1) - 0.1) > 1e-8 { errors.append("dB to linear amplitude") }
        power = AudioPower()
        power.add(decibels: 6)
        power.add(decibels: -160)
        if abs((power.rms ?? -1) - sqrt(0.5)) > 1e-8 { errors.append("Channel power normalization") }

        // Exercise the actual callback's buffer path with synthetic numbers, without a device.
        let meter = AudioLevelMeter()
        func inject(_ values: [Float]) -> Double? {
            var samples = values
            samples.withUnsafeMutableBytes { bytes in
                let buffer = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress)
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
                meter.receive(&list, now: 100)
            }
            return meter.level(now: 101)
        }
        if meter.level() != nil || inject([]) != nil || inject([0, 0]) != 0 || inject([.nan, .infinity]) != nil
            || inject([2, -2]) != 1 || inject([0.5, .nan, -0.5]) != 0.5
            || abs((inject([0, 1]) ?? -1) - sqrt(0.5)) > 1e-8 || meter.level(now: 500_000_100) != nil {
            errors.append("Audio buffer RMS, missing samples, clamping or expiry")
        }

        // A planar stereo callback must include both channels and release all buffers on return.
        let stereo = AudioBufferList.allocate(maximumBuffers: 2)
        defer { stereo.unsafeMutablePointer.deallocate() }
        var channels: [Float] = [0, 0, 0.5, -0.5]
        channels.withUnsafeMutableBytes { bytes in
            let stride = bytes.count / 2
            for channel in 0..<2 {
                stereo[channel] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(stride),
                    mData: bytes.baseAddress?.advanced(by: channel * stride))
            }
            meter.receive(UnsafePointer(stereo.unsafeMutablePointer), now: 200)
        }
        if abs((meter.level(now: 201) ?? -1) - sqrt(0.125)) > 1e-8 { errors.append("Planar stereo RMS") }

        do { errors += try checkLocalFile() } catch { errors.append("Silent WAV: \(error.localizedDescription)") }
        return errors
    }

    // Synthetic menu descriptors only. Never look up an app or query accessibility in self-tests.
    static func checkNeteaseControls() -> [String] {
        typealias Menu = NeteasePlayer.Controls
        func menu(_ names: [String], disabled: Set<String> = []) -> Menu {
            Menu(items: names.map { Menu.Item(name: $0, enabled: !disabled.contains($0)) })
        }
        var controls = menu(["播放/暂停", "升高音量", "降低音量"]).items
        controls.append(.init(name: "随机播放", enabled: true, checked: false))
        for name in ["关", "单曲", "全部"] {
            controls.append(.init(name: name, enabled: true, checked: name == "关", inRepeatMenu: true))
        }
        let ordered = Menu(items: controls)
        guard let result = try? ordered.snapshot(pid: 101),
              result.canAdjustVolume, ordered.index(for: .volumeUp) == 1, ordered.index(for: .volumeDown) == 2,
              result.playbackMode == "顺序播放", result.canChangeMode, ordered.index(for: .cycleMode) == 6
        else { return ["Netease repeat or volume controls"] }
        controls[6].checked = true
        guard Menu(items: controls).index(for: .cycleMode) == nil else { return ["Ambiguous repeat state"] }
        controls[4].checked = false
        guard Menu(items: controls).index(for: .cycleMode) == 5 else { return ["All to one"] }
        controls[6].checked = false
        controls[5].checked = true
        guard Menu(items: controls).index(for: .cycleMode) == 3 else { return ["One to shuffle"] }
        controls[3].checked = true
        guard Menu(items: controls).mode == .shuffle else { return ["Missing shuffle mark"] }
        controls[3].checked = nil
        guard Menu(items: controls).mode == nil, menu(["喜欢/取消喜欢", "Volume"]).index(for: .volumeUp) == nil
        else { return ["Unsupported checkbox or volume label"] }
        let playing = menu(["暂停", "下一个", "上一个"])
        guard let song = try? playing.snapshot(pid: 123),
              song.pid == 123, song.canSkip, song.canToggle, song.playbackKnown, song.playing,
              song.trackID.isEmpty, song.title.isEmpty, song.artist.isEmpty, song.album.isEmpty,
              !song.seekable, song.position == -1, song.duration == 0,
              playing.index(for: .toggle) == 0, playing.index(for: .next) == 1,
              playing.index(for: .previous) == 2, playing.index(for: .seek(1)) == nil,
              playing.index(for: .read) == nil else { return ["Netease native menu mapping"] }
        let stopped = menu(["Play", "Previous", "Next"], disabled: ["Next"])
        guard let idle = try? stopped.snapshot(pid: 123),
              idle.playbackKnown, !idle.playing, idle.canToggle, !idle.canSkip,
              stopped.index(for: .next) == nil else { return ["Netease disabled action"] }
        for label in ["播放/暂停", "Play/Pause"] {
            guard let value = try? menu([label]).snapshot(pid: 123),
                  value.canToggle, !value.playbackKnown, !value.canSkip else {
                return ["Netease ambiguous playback state"]
            }
        }
        let skip = menu(["播放", "上一首", "下一首"], disabled: ["播放"])
        guard let partial = try? skip.snapshot(pid: 123), partial.canSkip, !partial.playbackKnown,
              !partial.canToggle, skip.index(for: .toggle) == nil else { return ["Netease partial controls"] }
        for invalid in [menu([]), menu(["播放列表", "立即播放", "Next Page"]),
                        menu(["Play", "Pause"]), menu(["上一个", "上一个", "下一个"]),
                        menu(["暂停"], disabled: ["暂停"])] {
            do {
                _ = try invalid.snapshot(pid: 123)
                return ["Netease ambiguous or unavailable menu accepted"]
            } catch PlayerFailure.neteaseUnavailable {
                continue
            } catch { return ["Netease unexpected menu failure"] }
        }
        return []
    }

    private static func checkSpectrum() -> [String] {
        guard let spectrum = AudioSpectrum(sampleRate: 48_000), AudioSpectrum(sampleRate: .nan) == nil,
              spectrum.values(now: 0).isEmpty else { return ["Spectrum setup"] }
        func measure(_ bin: Int, at time: UInt64, gain: Double = 1) -> [Double] {
            let samples = (0..<AudioSpectrum.size).flatMap { index -> [Float] in
                let amplitude = Float(sin(2 * Double.pi * Double(bin * index) / Double(AudioSpectrum.size)))
                return [amplitude, -amplitude]
            }
            samples.withUnsafeBytes { data in
                let input = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(data.count),
                                        mData: UnsafeMutableRawPointer(mutating: data.baseAddress))
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: input)
                spectrum.receive(&list, now: time, gain: gain)
            }
            return spectrum.values(now: time)
        }
        let low = measure(5, at: 0)
        let throttled = measure(120, at: 1_000_000)
        let high = measure(200, at: 100_000_000)
        let silent = measure(0, at: 200_000_000)
        let muted = measure(35, at: 300_000_000, gain: 0)
        let zero = [Double](repeating: 0, count: AudioSpectrum.bands)
        guard low == throttled, low.count == AudioSpectrum.bands, high.count == low.count,
              (low + high).allSatisfy({ (0...1).contains($0) }),
              low.prefix(6).max() ?? 0 > 0.98, high.suffix(6).max() ?? 0 > 0.98,
              low.suffix(6).max() ?? 1 < 0.1, high.prefix(6).max() ?? 1 < 0.1,
              silent == zero, muted == zero, spectrum.values(now: 800_000_000).isEmpty
        else { return ["Spectrum bin order, stereo cancellation, gain, throttle or expiry"] }
        return []
    }

    // No picker, screen, OCR or app lookup. Pixels are generated in memory.
    private static func checkMiniRegions() -> [String] {
        guard MiniFrames.isMini(CGSize(width: 334, height: 50)),
              !MiniFrames.isMini(CGSize(width: 1057, height: 752)),
              MiniFrames.subtitle("甲 -- 乙") == ("甲", "乙"), MiniFrames.subtitle("甲乙").album.isEmpty,
              MiniFrames.subtitle("甲--乙") == ("甲", "乙"), MiniFrames.subtitle("甲 — 乙") == ("甲", "乙"),
              MiniFrames.subtitle("甲--乙--丙").album.isEmpty, MiniFrames.subtitle("甲--乙…").album.isEmpty else {
            return ["Mini window layout or subtitle validation"]
        }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 668, 100, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess,
              let buffer else { return ["Mini window test pixels"] }
        func draw(_ end: Int, gap: Bool = false) -> MiniFrames.Regions? {
            guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, 46, 100 * stride)
                for row in 78...81 {
                    memset(base + row * stride + 124 * 4, 65, 524 * 4)
                    memset(base + row * stride + 124 * 4, 175, end * 4)
                    if gap { memset(base + row * stride + 200 * 4, 46, 5 * 4) }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            return MiniFrames.regions(buffer)
        }
        guard let half = draw(262), half.progress == 0.5, half.title.width == 296,
              half.artist.height == 27, half.cover.width == 68, let cover = MiniFrames.compress(half.cover),
              AudioFileMetadata.thumbnail(cover) != nil, AudioFileMetadata.thumbnail(Data([0, 1])) == nil,
              draw(0)?.progress == nil, draw(524)?.progress == nil, draw(262, gap: true)?.progress == nil,
              draw(100)?.hash == half.hash else { return ["Mini crop, cover or unverified progress"] }
        return []
    }

    private static func checkLocalFile() throws -> [String] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MacDeck-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("silent.wav")
        // One second of unsigned 8-bit mono PCM at 8 kHz. No preparation or playback.
        var wav = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) }
        }
        append(UInt32(8036))
        wav.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(8000))
        append(UInt32(8000))
        append(UInt16(1))
        append(UInt16(8))
        wav.append(contentsOf: "data".utf8)
        append(UInt32(8000))
        wav.append(Data(repeating: 128, count: 8000))
        try wav.write(to: url)

        let player = LocalAudioPlayer()
        defer { player.stop() }
        player.volume = -2
        guard player.volume == 0 else { return ["Minimum local gain"] }
        player.volume = 2
        guard player.volume == 1 else { return ["Maximum local gain"] }
        player.volume = 0.35
        player.volume = .nan
        try player.load(url)
        guard player.volume == 0.35, player.spectrum().isEmpty, !player.isPlaying, player.level() == nil, abs(player.duration - 1) < 0.001 else {
            return ["Silent WAV load or duration: \(player.duration)"]
        }
        player.seek(0.375)
        player.seek(.nan)
        player.seek(.infinity)
        guard abs(player.position - 0.375) < 0.001 else { return ["Silent WAV seek: \(player.position)"] }
        player.seek(-1)
        guard player.position == 0 else { return ["Negative seek"] }
        player.stop()
        guard !player.isPlaying, player.position == 0, player.duration == 0, player.level() == nil else {
            return ["Stopped player retained a reading or track"]
        }
        return []
    }
}
