import CoreAudio
import Foundation

@MainActor
enum NativeAudioChecks {
    static func selfTest() -> [String] {
        var errors: [String] = []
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
        if tap.level() != nil { errors.append("Stopped tap reported a level") }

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
        try player.load(url)
        guard !player.isPlaying, player.level() == nil, abs(player.duration - 1) < 0.001 else {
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
