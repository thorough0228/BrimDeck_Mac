import Foundation

@MainActor protocol QueuePlayer: AnyObject {
    func load(_ url: URL) throws
    func play() -> Bool
    func pause()
    func stop()
    func seek(_ seconds: Double)
    var duration: Double { get }
    var position: Double { get }
    var isPlaying: Bool { get }
    func level() -> Double?
}

@MainActor protocol ProcessMeter: AnyObject {
    func start(pid: pid_t) throws
    func stop()
    func level() -> Double?
}

extension LocalAudioPlayer: QueuePlayer {}
extension PlayerLevelTap: ProcessMeter {}
