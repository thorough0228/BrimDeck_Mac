import AVFAudio
import Foundation

@MainActor
final class LocalAudioPlayer {
    private var player: AVAudioPlayer?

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
        player = audio
    }

    func play() -> Bool { player?.play() == true }
    func pause() { player?.pause() }
    func stop() {
        player?.stop()
        player = nil
    }

    func seek(_ seconds: Double) {
        guard seconds.isFinite else { return }
        player?.currentTime = max(0, min(duration, seconds))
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
