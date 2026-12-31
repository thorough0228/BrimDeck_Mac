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
    var volume: Double { get set }
    func level() -> Double?
    func spectrum() -> [Double]
}

@MainActor protocol ProcessMeter: AnyObject {
    func start(pid: pid_t) throws
    func stop()
    func level() -> Double?
    func spectrum() -> [Double]
}

extension QueuePlayer {
    var volume: Double { get { 1 } set {} }
    func spectrum() -> [Double] { [] }
}

extension ProcessMeter {
    func spectrum() -> [Double] { [] }
}

extension LocalAudioPlayer: QueuePlayer {}
extension PlayerLevelTap: ProcessMeter {}

@MainActor protocol MusicWindowReading: AnyObject {
    func start(pid: pid_t, onUpdate: @escaping @MainActor (String, String, String, Data?, Double?) -> Void,
               onStop: @escaping @MainActor (String) -> Void)
    func stop()
}

@available(macOS 15.2, *)
extension NeteaseWindowReader: MusicWindowReading {}
