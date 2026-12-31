import AppKit
import CoreAudio

@MainActor
final class PlayerLevelTap {
    private var session: ProcessTapSession?

    func start(pid: pid_t) throws {
        stop()
        guard #available(macOS 14.2, *) else {
            throw NativeAudioError("单进程电平需要 macOS 14.2 或更高版本。")
        }
        guard pid > 0, pid != getpid(), let app = NSRunningApplication(processIdentifier: pid),
              let bundle = app.bundleIdentifier, ["com.apple.Music", "com.spotify.client", "com.netease.163music"].contains(bundle),
              !app.isTerminated else {
            throw NativeAudioError("所选播放器进程不可用，请重新连接。")
        }
        let candidate = ProcessTapSession()
        do {
            try candidate.start(pid: pid)
            guard !app.isTerminated else { throw NativeAudioError("播放器已退出。") }
            session = candidate
        } catch {
            candidate.stop()
            throw error
        }
    }

    func level() -> Double? { session?.meter.level() }
    func spectrum() -> [Double] { session?.meter.spectrum() ?? [] }

    func stop() {
        session?.stop()
        session = nil
    }
}

private struct NativeAudioError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Owned only by PlayerLevelTap. The callback captures the meter, never the session or UI.
private final class ProcessTapSession {
    private(set) var meter = AudioLevelMeter()
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var io: AudioDeviceIOProcID?
    private var running = false

    deinit { stop() }

    private func check(_ status: OSStatus, _ message: String) throws {
        guard status == noErr else {
            throw NativeAudioError("\(message)（\(status)）")
        }
    }

    private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    @available(macOS 14.2, *)
    private func audioProcess(for pid: pid_t) throws -> AudioObjectID {
        var property = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var qualifier = pid
        var process = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: process))
        let unavailable = "播放器音频进程不可用，请播放后重试。"
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property,
            UInt32(MemoryLayout<pid_t>.size), &qualifier, &size, &process), unavailable)
        guard process != kAudioObjectUnknown else { throw NativeAudioError(unavailable) }
        property = address(kAudioProcessPropertyPID)
        var resolved: pid_t = 0
        size = UInt32(MemoryLayout<pid_t>.size)
        try check(AudioObjectGetPropertyData(process, &property, 0, nil, &size, &resolved), unavailable)
        guard resolved == pid else { throw NativeAudioError(unavailable) }
        return process
    }

    @available(macOS 14.2, *)
    func start(pid: pid_t) throws {
        let process = try audioProcess(for: pid)
        let description = CATapDescription(stereoMixdownOfProcesses: [process])
        description.uuid = UUID()
        description.name = "MacDeck 播放器电平"
        description.isPrivate = true
        description.isExclusive = false
        description.muteBehavior = .unmuted
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { description.isProcessRestoreEnabled = false }
        #endif
        guard description.isPrivate, !description.isExclusive, description.processes == [process],
              description.muteBehavior == .unmuted else {
            throw NativeAudioError("无法将电平分析限定到所选播放器。")
        }
        let failed = "无法开启电平，请检查系统音频录制权限。"
        try check(AudioHardwareCreateProcessTap(description, &tap), failed)
        guard tap != kAudioObjectUnknown else { throw NativeAudioError(failed) }

        var property = address(kAudioTapPropertyFormat)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        try check(AudioObjectGetPropertyData(tap, &property, 0, nil, &size, &format), "无法读取电平格式。")
        guard format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0 else {
            throw NativeAudioError("播放器的音频格式不支持电平分析。")
        }

        meter = AudioLevelMeter(sampleRate: format.mSampleRate)

        // No hardware input, output subdevice, global tap, or change to the default route.
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: description.name,
            kAudioAggregateDeviceUIDKey: "app.macdeck.level." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]
        ]
        try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate), "无法建立私有电平设备。")
        guard aggregate != kAudioObjectUnknown else { throw NativeAudioError("电平设备不可用。") }
        try check(AudioDeviceCreateIOProcIDWithBlock(&io, aggregate, nil) { [meter] _, input, _, _, _ in
            meter.receive(input)
        }, "无法注册电平回调。")
        guard let io else { throw NativeAudioError("电平回调不可用。") }
        try check(AudioDeviceStart(aggregate, io), failed)
        running = true
    }

    func stop() {
        if let io {
            if running { AudioDeviceStop(aggregate, io) }
            AudioDeviceDestroyIOProcID(aggregate, io)
            self.io = nil
            running = false
        }
        if aggregate != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregate)
            aggregate = AudioObjectID(kAudioObjectUnknown)
        }
        if #available(macOS 14.2, *), tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = AudioObjectID(kAudioObjectUnknown)
        }
    }
}
