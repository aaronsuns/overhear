import AVFoundation
import CoreAudio
import Foundation

/// Records the user's microphone.
///
/// With a `deviceUID` it records that device. Without one it follows the meeting app: the
/// mic the app records from (checked every 2 s), else the system default input. When the
/// device changes (headset plugged in or out), the source restarts on the new device.
public final class MicSource: CaptureSource, @unchecked Sendable {
    public let deviceUID: String?
    public let followBundleIDs: [String]
    /// The last error from (re)starting capture (for diagnostics).
    public private(set) var lastError: String?
    public private(set) var lastFormat: String?
    /// The device being recorded, nil = system default (for diagnostics).
    public private(set) var currentUID: String?
    private var timer: DispatchSourceTimer?
    public let isSystemWide = false
    public let buffers: AsyncStream<AVAudioPCMBuffer>
    public let restarts: AsyncStream<Void>
    private let continuation: AsyncStream<AVAudioPCMBuffer>.Continuation
    private let restartContinuation: AsyncStream<Void>.Continuation
    private var engine = AVAudioEngine()
    private var observer: NSObjectProtocol?
    private var running = false

    public init(deviceUID: String?, followBundleIDs: [String] = []) {
        self.deviceUID = deviceUID
        self.followBundleIDs = followBundleIDs
        currentUID = deviceUID
        (buffers, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(500))
        (restarts, restartContinuation) = AsyncStream.makeStream()
    }

    public func start() throws {
        if deviceUID == nil, !followBundleIDs.isEmpty {
            currentUID = AudioProcesses.inputDeviceUID(of: AudioProcesses.objects(for: followBundleIDs))
        }
        try startEngine()
        running = true
        if deviceUID == nil, !followBundleIDs.isEmpty {
            let t = DispatchSource.makeTimerSource(queue: .main)
            t.schedule(deadline: .now() + 2, repeating: 2)
            t.setEventHandler { [weak self] in self?.follow() }
            t.resume()
            timer = t
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, self.running, (note.object as? AVAudioEngine) === self.engine else { return }
            self.restart()
        }
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        running = false
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        continuation.finish()
        restartContinuation.finish()
    }

    private func restart() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine = AVAudioEngine()
        do {
            try startEngine()
            lastError = nil
            restartContinuation.yield()
        } catch {
            lastError = "\(error)"
        }
    }

    private func follow() {
        guard running else { return }
        let observed = AudioProcesses.inputDeviceUID(of: AudioProcesses.objects(for: followBundleIDs))
        guard let next = DeviceFollower.nextDevice(current: currentUID, observed: observed,
                                                   fallback: CA.defaultInputDeviceUID())
        else { return }
        currentUID = next
        restart()
    }

    private func startEngine() throws {
        let input = engine.inputNode
        if let uid = currentUID, let dev = Self.deviceID(forUID: uid), let unit = input.audioUnit {
            var d = dev
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &d, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        lastFormat = "\(format.sampleRate) Hz \(format.channelCount) ch"
        guard format.channelCount > 0, format.sampleRate > 0 else { throw CaptureError.noInputDevice }
        let cont = continuation
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            if let copy = copyBuffer(buffer.audioBufferList, format: buffer.format) { cont.yield(copy) }
        }
        engine.prepare()
        try engine.start()
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        let devices: [AudioObjectID] = CA.array(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        return devices.first { CA.string($0, kAudioDevicePropertyDeviceUID) == uid }
    }

    /// Input devices as (uid, name), for the settings window.
    public static func inputDevices() -> [(uid: String, name: String)] {
        let devices: [AudioObjectID] = CA.array(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        return devices.compactMap { dev in
            var addr = CA.address(kAudioDevicePropertyStreamConfiguration, scope: kAudioObjectPropertyScopeInput)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(dev, &addr, 0, nil, &size) == noErr, size > 0 else { return nil }
            let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
            defer { raw.deallocate() }
            guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, raw) == noErr else { return nil }
            let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
            guard list.reduce(0, { $0 + Int($1.mNumberChannels) }) > 0,
                  let uid = CA.string(dev, kAudioDevicePropertyDeviceUID)
            else { return nil }
            return (uid, CA.string(dev, kAudioObjectPropertyName) ?? uid)
        }
    }

    deinit {
        stop()
        continuation.finish()
        restartContinuation.finish()
    }
}
