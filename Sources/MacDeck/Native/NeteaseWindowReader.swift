import AppKit
import ScreenCaptureKit
import Vision
import ImageIO
import UniformTypeIdentifiers
import os

/// Constructing a reader never opens the picker. Its only input is the system's
/// single-window grant; do not enumerate displays, applications or shared content.
@MainActor
final class NeteaseWindowReader {
    typealias Update = @MainActor (String, String, String, Data?, Double?) -> Void
    typealias Stop = @MainActor (String) -> Void
    private var cancel: (@MainActor () -> Void)?

    deinit {
        if let cancel { Task { @MainActor in cancel() } }
    }

    func start(pid: pid_t, onUpdate: @escaping Update, onStop: @escaping Stop) {
        stop()
        guard #available(macOS 15.2, *) else {
            onStop("识别网易云窗口需要 macOS 15.2 或更高版本")
            return
        }
        guard pid > 0, pid != getpid(), let app = NSRunningApplication(processIdentifier: pid),
              app.bundleIdentifier == MediaSource.netease.bundleID, !app.isTerminated, app.isFinishedLaunching else {
            onStop("请重新连接网易云音乐")
            return
        }
        let session = WindowGrant(app: app, update: onUpdate) { [weak self] error in
            self?.cancel = nil
            onStop(error)
        }
        cancel = { session.close() }
        session.present()
    }

    func stop() {
        cancel?()
        cancel = nil
    }
}

@available(macOS 15.2, *)
@MainActor
private final class WindowGrant: NSObject, SCContentSharingPickerObserver, SCStreamDelegate {
    private let app: NSRunningApplication
    private let update: NeteaseWindowReader.Update
    private let stopped: NeteaseWindowReader.Stop
    private var open = true
    private var stream: SCStream?
    private var frames: MiniFrames?
    private var termination: NSKeyValueObservation?
    private let picker = SCContentSharingPicker.shared
    private let queue = DispatchQueue(label: "app.macdeck.netease.mini", qos: .utility)

    init(app: NSRunningApplication, update: @escaping NeteaseWindowReader.Update,
         stopped: @escaping NeteaseWindowReader.Stop) {
        self.app = app
        self.update = update
        self.stopped = stopped
    }

    func present() {
        termination = app.observe(\.isTerminated, options: [.new]) { [weak self] _, change in
            if change.newValue == true {
                Task { @MainActor in self?.close("网易云音乐已退出") }
            }
        }
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow]
        config.allowsChangingSelectedContent = false
        picker.defaultConfiguration = config
        picker.maximumStreamCount = 1
        picker.add(self)
        picker.isActive = true
        picker.present(using: .window)
    }

    func close(_ reason: String? = nil) {
        guard open else { return }
        open = false
        termination = nil
        frames?.cancel()
        if let stream {
            if let frames { try? stream.removeStreamOutput(frames, type: .screen) }
            stream.stopCapture(completionHandler: nil)
        }
        frames = nil
        stream = nil
        picker.remove(self)
        picker.isActive = false
        if let reason { stopped(reason) }
    }

    private var current: Bool {
        !app.isTerminated && app.bundleIdentifier == MediaSource.netease.bundleID &&
            NSRunningApplication(processIdentifier: app.processIdentifier) == app
    }

    private func selected(_ filter: SCContentFilter) {
        guard open else { return }
        guard stream == nil, current, filter.style == .window, filter.includedWindows.count == 1,
              let window = filter.includedWindows.first, let owner = window.owningApplication,
              owner.processID == app.processIdentifier, owner.bundleIdentifier == app.bundleIdentifier else {
            close("仅可选择当前连接的网易云音乐窗口")
            return
        }
        guard MiniFrames.isMini(window.frame.size) else {
            close("请先切换至网易云音乐迷你模式，再选择迷你窗口")
            return
        }
        let config = SCStreamConfiguration()
        config.width = 668
        config.height = 100
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 3
        config.minimumFrameInterval = CMTime(seconds: 1, preferredTimescale: 60)
        config.capturesAudio = false
        config.captureMicrophone = false
        config.showsCursor = false
        config.includeChildWindows = false
        config.ignoreShadowsSingleWindow = true
        config.preservesAspectRatio = true
        let capture = SCStream(filter: filter, configuration: config, delegate: self)
        let output = MiniFrames(app: app) { [weak self] result in
            guard let self, self.open else { return }
            guard self.current, let result else { self.close("迷你窗口已关闭或布局已改变"); return }
            self.update(result.title, result.artist, result.album, result.cover, result.progress)
        }
        stream = capture
        frames = output
        do { try capture.addStreamOutput(output, type: .screen, sampleHandlerQueue: queue) }
        catch { close("无法识别所选迷你窗口"); return }
        Task { @MainActor [weak self] in
            guard self?.open == true else { return }
            do {
                try await capture.startCapture()
                if self?.open != true { try? await capture.stopCapture() }
            } catch { self?.close("无法开始共享，请重新选择迷你窗口") }
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                                          for stream: SCStream?) {
        Task { @MainActor [weak self] in
            if stream == nil { self?.selected(filter) } else { self?.close("") }
        }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak self] in self?.close("") }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor [weak self] in self?.close("系统窗口选择器不可用") }
    }
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in self?.close("") }
    }
    nonisolated func streamDidBecomeInactive(_ stream: SCStream) {
        Task { @MainActor [weak self] in self?.close("") }
    }
}

final class MiniFrames: NSObject, SCStreamOutput {
    struct Result: Equatable {
        let title: String
        let artist: String
        let album: String
        let cover: Data?
        var progress: Double?
    }
    private let app: NSRunningApplication
    private let callback: @MainActor (Result?) -> Void
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private var fingerprint: Int?
    private var last: Result?

    init(app: NSRunningApplication, callback: @escaping @MainActor (Result?) -> Void) {
        self.app = app
        self.callback = callback
    }

    func cancel() { cancelled.withLock { $0 = true } }
    private var active: Bool { !cancelled.withLock { $0 } && !app.isTerminated }

    static func isMini(_ size: CGSize) -> Bool {
        abs(size.width - 334) <= 1 && abs(size.height - 50) <= 1
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, active, sampleBuffer.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              let code = info[.status] as? Int, let status = SCFrameStatus(rawValue: code) else { return }
        if status == .idle || status == .started { return }
        guard status == .complete, let frame = sampleBuffer.imageBuffer,
              let rect = Self.frameRect(info[.contentRect]), rect.height > 0,
              abs(rect.width / rect.height - 6.68) < 0.12,
              let parts = Self.regions(frame) else {
            cancel()
            Task { @MainActor [callback] in callback(nil) }
            return
        }
        var value: Result
        if let previous = last, fingerprint == parts.hash {
            value = previous
        } else {
            guard active else { return }
            let title = Self.line(parts.title)
            guard active else { return }
            let info = Self.subtitle(title.isEmpty ? "" : Self.line(parts.artist, isSubtitle: true))
            value = Result(title: title, artist: info.artist, album: info.album,
                           cover: title.isEmpty ? nil : Self.compress(parts.cover))
            fingerprint = parts.hash
        }
        value.progress = parts.progress
        guard active, value != last else { return }
        last = value
        Task { @MainActor [callback] in callback(value) }
    }

    private static func frameRect(_ value: Any?) -> CGRect? {
        if let rect = value as? CGRect { return rect }
        if let fields = value as? NSDictionary { return CGRect(dictionaryRepresentation: fields) }
        return nil
    }

    struct Regions {
        let title: CGImage
        let artist: CGImage
        let cover: CGImage
        let hash: Int
        let progress: Double?
    }

    // Accept only two contiguous plateaus with a common transition across
    // adjacent scan lines. Compare against the local background, not a theme color.
    private static func progress(_ pixels: UnsafeMutableRawPointer, stride: Int) -> Double? {
        func luma(_ x: Int, _ y: Int) -> Int {
            let pixel = pixels.advanced(by: y * stride + x * 4).assumingMemoryBound(to: UInt8.self)
            return (Int(pixel[0]) + 6 * Int(pixel[1]) + 3 * Int(pixel[2])) / 10
        }
        func boundary(_ y: Int) -> Int? {
            let left = luma(130, y), right = luma(641, y)
            let bg = luma(641, 86)
            guard abs(right - bg) >= 7, abs(left - right) >= 15,
                  abs(left - bg) > abs(right - bg) + 8 else { return nil }
            let tolerance = min(12, abs(left - right) / 4)
            var firstRight: Int?
            var edgeWidth = 0
            for x in 129...642 {
                let value = luma(x, y)
                if abs(value - left) <= tolerance {
                    if firstRight != nil || edgeWidth > 0 { return nil }
                } else if abs(value - right) <= tolerance {
                    if firstRight == nil { firstRight = x }
                } else {
                    if firstRight != nil || edgeWidth >= 3 { return nil }
                    edgeWidth += 1
                }
            }
            return firstRight
        }
        guard let a = boundary(79), let b = boundary(80), abs(a - b) <= 2 else { return nil }
        return (Double(a + b) / 2 - 124) / 524
    }

    /// Only three bounded rectangles leave the pixel buffer. No full-window image
    /// is constructed or submitted to Vision. Coordinates are top-left BGRA pixels.
    static func regions(_ frame: CVPixelBuffer) -> Regions? {
        guard CVPixelBufferGetWidth(frame) == 668, CVPixelBufferGetHeight(frame) == 100,
              CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        let stride = CVPixelBufferGetBytesPerRow(frame)
        guard stride >= 668 * 4, let pixels = CVPixelBufferGetBaseAddress(frame) else { return nil }
        var hash = Hasher()
        func region(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> CGImage? {
            var bytes = Data(capacity: w * h * 4)
            for row in y..<(y + h) {
                bytes.append(pixels.advanced(by: row * stride + x * 4).assumingMemoryBound(to: UInt8.self), count: w * 4)
            }
            hash.combine(bytes)
            guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
            let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: format),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
        guard let title = region(124, 14, 296, 32), let artist = region(124, 49, 296, 27),
              let cover = region(48, 16, 68, 68) else { return nil }
        return Regions(title: title, artist: artist, cover: cover, hash: hash.finalize(),
                       progress: progress(pixels, stride: stride))
    }

    /// A tight row crop needs margin around the glyphs. Pad using a sample
    /// inside this crop, never pixels from adjacent controls or other rows.
    static func line(_ image: CGImage, isSubtitle: Bool = false) -> String {
        func recognize(scale: Int, english: Bool) -> (text: String, confidence: Float)? {
            guard let ctx = CGContext(data: nil, width: (image.width + 16) * scale,
                                      height: (image.height + 16) * scale, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let corner = image.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)) else { return nil }
            ctx.draw(corner, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 8 * scale, y: 8 * scale, width: image.width * scale, height: image.height * scale))
            guard let padded = ctx.makeImage() else { return nil }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = english ? ["en-US"] : ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = false
            request.minimumTextHeight = 0.1
            do { try VNImageRequestHandler(cgImage: padded, options: [:]).perform([request]) }
            catch { return nil }
            let items = (request.results ?? []).sorted { $0.boundingBox.minX < $1.boundingBox.minX }
            guard (1...4).contains(items.count) else { return nil }
            var words: [String] = []
            var confidence: Float = 1
            for observation in items {
                guard let text = observation.topCandidates(1).first else { return nil }
                confidence = min(confidence, text.confidence)
                words.append(text.string)
            }
            let line = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.count <= 100, line.rangeOfCharacter(from: .alphanumerics) != nil else { return nil }
            return (line, confidence)
        }
        guard let best = recognize(scale: 3, english: false) else { return "" }
        if best.confidence >= 0.65 && (!isSubtitle || !subtitle(best.text).album.isEmpty) { return best.text }
        let latin = best.text.utf8.allSatisfy { $0 < 128 }
        guard let check = recognize(scale: 2, english: latin) else { return "" }
        if best.text == check.text && min(best.confidence, check.confidence) >= 0.5 { return best.text }
        // Vision can join the pair of dashes at one scale. Require both
        // readings to agree on both names, with a full separator in at least one.
        if isSubtitle, min(best.confidence, check.confidence) >= 0.3 {
            for (primary, other) in [(best.text, check.text), (check.text, best.text)] {
                let split = subtitle(primary)
                guard !split.album.isEmpty else { continue }
                if split == subtitle(other) { return primary }
                let fields = other.components(separatedBy: "-").map { $0.trimmingCharacters(in: .whitespaces) }
                if fields == [split.artist, split.album] { return primary }
            }
        }
        return ""
    }

    static func subtitle(_ line: String) -> (artist: String, album: String) {
        let parts = line.replacingOccurrences(of: "——", with: "--")
            .replacingOccurrences(of: "—", with: "--")
            .replacingOccurrences(of: " – ", with: "--")
            .components(separatedBy: "--")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[0].isEmpty, !parts[0].hasSuffix("-"),
              !parts[1].hasPrefix("-") else { return ("", "") }
        let album = parts[1]
        return (parts[0], album.hasSuffix("…") || album.hasSuffix("...") ? "" : album)
    }

    static func compress(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
