import Accelerate
import AudioToolbox
import Foundation
import os

/// The input belongs to the caller. Only a fixed number of band magnitudes
/// survives a transform. The audio thread skips work when the reader holds the lock.
final class AudioSpectrum: Sendable {
    static let size = 1024
    static let bands = 24
    private let storage: OSAllocatedUnfairLock<Transform>

    init?(sampleRate: Double) {
        guard let fft = Transform(sampleRate: sampleRate) else { return nil }
        storage = OSAllocatedUnfairLock(initialState: fft)
    }

    func receive(_ input: UnsafePointer<AudioBufferList>, now: UInt64, gain: Double = 1) {
        storage.withLockIfAvailableUnchecked { fft in
            if let last = fft.timestamp, now >= last, now - last < 33_000_000 { return }
            fft.analyze(input, now: now, gain: gain)
        }
    }

    func values(now: UInt64) -> [Double] {
        storage.withLock { fft in
            guard let last = fft.timestamp, now >= last, now - last < 500_000_000 else { return [] }
            // Explicit copy on the consumer, so the next callback never triggers array COW.
            return fft.levels.map { Double($0) }
        }
    }

    /// All mutable buffers are accessed only under storage's lock.
    private final class Transform: @unchecked Sendable {
        let plan: vDSP_DFT_Setup
        var timestamp: UInt64?
        var levels = [Float](repeating: 0, count: bands)
        private let bin: [Int]
        private var window = [Float](repeating: 0, count: size)
        private var real = [Float](repeating: 0, count: size)
        private let imaginary = [Float](repeating: 0, count: size)
        private var x = [Float](repeating: 0, count: size)
        private var y = [Float](repeating: 0, count: size)
        private var windowSize = 0

        init?(sampleRate: Double) {
            guard (8000...384000).contains(sampleRate),
                  let plan = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(size), .FORWARD) else { return nil }
            self.plan = plan
            let high = min(18_000, sampleRate / 2)
            // Logarithmic bands with extra width near DC to match the FFT resolution.
            bin = (0..<(size / 2)).map { i in
                let hz = Double(i) * sampleRate / Double(size)
                guard i > 0, hz <= high else { return -1 }
                return min(bands - 1, Int(Double(bands) * log1p(hz / 300) / log1p(high / 300)))
            }
        }

        deinit { vDSP_DFT_DestroySetup(plan) }

        func analyze(_ input: UnsafePointer<AudioBufferList>, now: UInt64, gain: Double) {
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            timestamp = nil
            for i in levels.indices { levels[i] = 0 }
            guard gain.isFinite, gain >= 0, buffers.count <= 8 else { return }
            var analyzed = 0
            for buffer in buffers {
                let channels = Int(buffer.mNumberChannels)
                let bytes = Int(buffer.mDataByteSize)
                guard let data = buffer.mData, (1...8).contains(channels), bytes.isMultiple(of: 4 * channels) else { continue }
                let count = min(size, bytes / (4 * channels))
                guard count >= 32 else { continue }
                if count != windowSize {
                    vDSP_hann_window(&window, vDSP_Length(count), Int32(vDSP_HANN_DENORM))
                    windowSize = count
                }
                let samples = data.assumingMemoryBound(to: Float.self)
                for channel in 0..<min(channels, 2 - analyzed) {
                    var valid = true
                    for i in 0..<count {
                        let value = samples[i * channels + channel]
                        if !value.isFinite { valid = false; break }
                        real[i] = value * window[i]
                    }
                    if !valid {
                        vDSP_vclr(&real, 1, vDSP_Length(size))
                        continue
                    }
                    // Preserve anti-phase stereo by taking the stronger channel per band.
                    vDSP_DFT_Execute(plan, real, imaginary, &x, &y)
                    for i in bin.indices where bin[i] >= 0 {
                        let power = x[i] * x[i] + y[i] * y[i]
                        if power.isFinite && power > levels[bin[i]] { levels[bin[i]] = power }
                    }
                    vDSP_vclr(&real, 1, vDSP_Length(size))
                    vDSP_vclr(&x, 1, vDSP_Length(size))
                    vDSP_vclr(&y, 1, vDSP_Length(size))
                    analyzed += 1
                    if analyzed == 2 { break }
                }
                if analyzed == 2 { break }
            }
            guard analyzed > 0 else { return }
            let scale = Float(gain) * 4 / Float(windowSize)
            for i in levels.indices {
                let amplitude = sqrt(levels[i]) * scale
                levels[i] = amplitude > 0 ? min(1, max(0, 1 + 20 * log10(amplitude) / 72)) : 0
            }
            timestamp = now
        }
    }
}

/// Only created for a user-selected local file. No microphone or output device is used.
actor LocalSpectrumReader {
    private let url: URL
    private var decoder: Decoder?
    private var attempted = false

    init(url: URL) { self.url = url }

    func read(at time: Double, gain: Double) -> [Double] {
        guard !Task.isCancelled, time.isFinite, time >= 0 else { return [] }
        if !attempted {
            attempted = true
            decoder = Decoder(url)
        }
        guard let decoder, !Task.isCancelled else { return [] }
        return decoder.read(time, gain: gain)
    }

    // Some compressed files can fail even an in-range seek. Use the status-
    // returning API: AVAudioFile.framePosition can raise an Objective-C exception.
    private final class Decoder {
        let file: ExtAudioFileRef
        let rate: Double
        let channels: Int
        let analyzer: AudioSpectrum
        var samples: [Float]

        init?(_ url: URL) {
            var ref: ExtAudioFileRef?
            guard url.isFileURL, ExtAudioFileOpenURL(url as CFURL, &ref) == noErr, let ref else { return nil }
            var format = AudioStreamBasicDescription()
            var bytes = UInt32(MemoryLayout.size(ofValue: format))
            guard ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileDataFormat, &bytes, &format) == noErr,
                  (1...8).contains(format.mChannelsPerFrame),
                  let spectrum = AudioSpectrum(sampleRate: format.mSampleRate) else {
                ExtAudioFileDispose(ref)
                return nil
            }
            let stride = format.mChannelsPerFrame * UInt32(MemoryLayout<Float>.stride)
            var pcm = AudioStreamBasicDescription(mSampleRate: format.mSampleRate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: stride, mFramesPerPacket: 1,
                mBytesPerFrame: stride, mChannelsPerFrame: format.mChannelsPerFrame, mBitsPerChannel: 32, mReserved: 0)
            guard ExtAudioFileSetProperty(ref, kExtAudioFileProperty_ClientDataFormat, bytes, &pcm) == noErr else {
                ExtAudioFileDispose(ref)
                return nil
            }
            file = ref
            rate = format.mSampleRate
            channels = Int(format.mChannelsPerFrame)
            analyzer = spectrum
            samples = [Float](repeating: 0, count: AudioSpectrum.size * channels)
        }

        deinit { ExtAudioFileDispose(file) }

        func read(_ time: Double, gain: Double) -> [Double] {
            let offset = time * rate
            guard offset >= 0, offset < Double(Int64.max),
                  ExtAudioFileSeek(file, Int64(offset)) == noErr, !Task.isCancelled else { return [] }
            return samples.withUnsafeMutableBytes { data in
                defer { if let base = data.baseAddress { memset(base, 0, data.count) } }
                let buffer = AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(data.count), mData: data.baseAddress)
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
                var frames = UInt32(AudioSpectrum.size)
                guard ExtAudioFileRead(file, &frames, &list) == noErr, frames > 0,
                      frames <= AudioSpectrum.size, !Task.isCancelled else { return [] }
                list.mBuffers.mDataByteSize = frames * UInt32(channels * MemoryLayout<Float>.stride)
                let now = DispatchTime.now().uptimeNanoseconds
                analyzer.receive(&list, now: now, gain: gain)
                return analyzer.values(now: now)
            }
        }
    }
}
