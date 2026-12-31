import AVFAudio
import Foundation

@MainActor
final class LocalAudioPlayer {
    private var player: AVAudioPlayer?
    private var analyzer: LocalSpectrumReader?
    private var analysis: Task<Void, Never>?
    private var bands: [Double] = []
    private var sampledAt = -1.0
    private var gain = 1.0

    var volume: Double {
        get { gain }
        set {
            guard newValue.isFinite else { return }
            gain = min(1, max(0, newValue))
            player?.volume = Float(gain)
            invalidateBands()
        }
    }

    var duration: Double { player?.duration ?? 0 }
    var position: Double {
        guard let time = player?.currentTime, time.isFinite else { return 0 }
        return min(duration, max(0, time))
    }
    var isPlaying: Bool { player?.isPlaying == true }

    func load(_ url: URL) throws {
        stop()
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let audio = try AVAudioPlayer(contentsOf: url)
        guard audio.duration.isFinite, audio.duration > 0, audio.numberOfChannels > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        audio.isMeteringEnabled = true
        audio.volume = Float(gain)
        player = audio
        analyzer = LocalSpectrumReader(url: url)
    }

    func play() -> Bool { player?.play() == true }
    func pause() { player?.pause(); invalidateBands() }
    func stop() {
        player?.stop()
        player = nil
        analyzer = nil
        invalidateBands()
    }

    func seek(_ seconds: Double) {
        guard seconds.isFinite else { return }
        invalidateBands()
        player?.currentTime = max(0, min(duration, seconds))
    }

    private func invalidateBands() {
        analysis?.cancel()
        analysis = nil
        bands = []
        sampledAt = -1
    }

    /// A separate decoder reads one small window at the actual playhead on demand.
    /// It never starts another audio output or records the system mix.
    func spectrum() -> [Double] {
        guard isPlaying, let analyzer else { return [] }
        let time = position
        if analysis == nil {
            analysis = Task { [weak self, gain] in
                let result = await analyzer.read(at: time, gain: gain)
                guard !Task.isCancelled, let self else { return }
                self.analysis = nil
                self.sampledAt = time
                self.bands = result
            }
        }
        return abs(time - sampledAt) < 0.5 ? bands : []
    }

    func level() -> Double? {
        guard let player, player.isPlaying else { return nil }
        player.updateMeters()
        var power = AudioPower()
        for channel in 0..<player.numberOfChannels {
            power.add(decibels: Double(player.averagePower(forChannel: channel)))
        }
        return power.rms
    }
}
