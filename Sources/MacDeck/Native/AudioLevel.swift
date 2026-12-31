import CoreAudio
import Foundation
import os

/// Sum power across all channels before taking the root, including silent channels.
struct AudioPower {
    private var sum = 0.0
    private var count = 0

    mutating func add(decibels: Double) {
        if decibels == -.infinity || decibels.isFinite {
            if decibels > -160 { sum += pow(10, min(0, decibels) / 10) }
            count += 1
        }
    }

    mutating func add(samples: UnsafeBufferPointer<Float>) {
        for sample in samples where sample.isFinite {
            let value = Double(sample)
            sum += value * value
            count += 1
        }
    }

    var rms: Double? {
        guard count > 0, sum.isFinite else { return nil }
        return min(1, sqrt(sum / Double(count)))
    }
}

/// The IO block never waits on the UI. A missed update is preferable to blocking audio.
/// Each tap has a separate mailbox, so a late callback cannot update another source.
final class AudioLevelMeter: Sendable {
    private struct Reading: Sendable {
        let level: Double
        let time: UInt64
    }
    private let latest = OSAllocatedUnfairLock<Reading?>(initialState: nil)

    private let analyzer: AudioSpectrum?

    init(sampleRate: Double = 0) {
        analyzer = AudioSpectrum(sampleRate: sampleRate)
    }

    func spectrum() -> [Double] { analyzer?.values(now: DispatchTime.now().uptimeNanoseconds) ?? [] }

    func receive(_ input: UnsafePointer<AudioBufferList>, now: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        var power = AudioPower()
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard buffers.count <= 8 else { return }
        for buffer in buffers {
            let bytes = Int(buffer.mDataByteSize)
            guard let data = buffer.mData, bytes > 0, bytes.isMultiple(of: MemoryLayout<Float>.stride) else { continue }
            power.add(samples: UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self),
                                                   count: min(8192, bytes / MemoryLayout<Float>.stride)))
        }
        let reading = power.rms.map { Reading(level: $0, time: now) }
        latest.withLockIfAvailable { $0 = reading }
        analyzer?.receive(input, now: now)
    }

    func level(now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Double? {
        guard let reading = latest.withLock({ $0 }), now >= reading.time,
              now - reading.time < 500_000_000 else { return nil }
        return reading.level
    }
}
