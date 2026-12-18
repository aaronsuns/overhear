import AVFoundation
import CoreAudio
import Foundation

/// Records the user's microphone.
///
/// Reads the input device directly through a Core Audio IO proc, input only: it never opens
/// the device's output side or changes the device's settings, so it cannot disturb the
/// meeting app on the same headset. (AVAudioEngine opens input and output together; moving it
/// onto AirPods during a call broke the meeting app's audio.)
///
/// With a `deviceUID` it records that device. Without one it follows the meeting app: the
/// mic the app records from (checked every 2 s), else the system default input.
public final class MicSource: CaptureSource, @unchecked Sendable {
    public let deviceUID: String?
    public let followBundleIDs: [String]
    public let isSystemWide = false
    public let buffers: AsyncStream<AVAudioPCMBuffer>
    public let restarts: AsyncStream<Void>
    /// The device being recorded (for diagnostics).
    public private(set) var currentUID: String?
    /// The last error from (re)starting capture (for diagnostics).
    public private(set) var lastError: String?
    public private(set) var lastFormat: String?

    private let continuation: AsyncStream<AVAudioPCMBuffer>.Continuation
    private let restartContinuation: AsyncStream<Void>.Continuation
    private let ioQueue = DispatchQueue(label: "overhear.mic.io", qos: .userInitiated)
    private let control = DispatchQueue(label: "overhear.mic.control")
    private var timer: DispatchSourceTimer?
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var rate: Float64 = 0

    public init(deviceUID: String?, followBundleIDs: [String] = []) {
        self.deviceUID = deviceUID
        self.followBundleIDs = followBundleIDs
        (buffers, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(500))
        (restarts, restartContinuation) = AsyncStream.makeStream()
    }

    public func start() throws {
        try control.sync {
            let uid = deviceUID
                ?? (followBundleIDs.isEmpty ? nil
                    : AudioProcesses.inputDeviceUID(of: AudioProcesses.objects(for: followBundleIDs)))
                ?? CA.defaultInputDeviceUID()
            guard let uid else { throw CaptureError.noInputDevice }
            try open(uid)
        }
        let t = DispatchSource.makeTimerSource(queue: control)
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { [weak self] in self?.check() }
        t.resume()
        timer = t
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        control.sync { close() }
        continuation.finish()
        restartContinuation.finish()
    }

    /// On the control queue: follow the meeting app's mic, and reopen if the device's rate changed.
    private func check() {
        var target = currentUID
        if deviceUID == nil {
            let observed = followBundleIDs.isEmpty ? nil
                : AudioProcesses.inputDeviceUID(of: AudioProcesses.objects(for: followBundleIDs))
            if let next = DeviceFollower.nextDevice(current: currentUID, observed: observed,
                                                    fallback: CA.defaultInputDeviceUID()) {
                target = next
            }
        }
        let nowRate: Float64 = deviceID == kAudioObjectUnknown ? 0
            : CA.value(deviceID, kAudioDevicePropertyNominalSampleRate, default: 0)
        guard let uid = target, uid != currentUID || nowRate != rate || procID == nil else { return }
        close()
        do {
            try open(uid)
            lastError = nil
            restartContinuation.yield()
        } catch {
            lastError = "\(error)"
        }
    }

    /// On the control queue.
    private func open(_ uid: String) throws {
        guard let dev = Self.deviceID(forUID: uid) else { throw CaptureError.noInputDevice }
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = CA.address(kAudioDevicePropertyStreamFormat, scope: kAudioObjectPropertyScopeInput)
        try CA.check(AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &asbd), "Reading the microphone format")
        let nominal: Float64 = CA.value(dev, kAudioDevicePropertyNominalSampleRate, default: 0)
        asbd = CaptureFormat.effective(tap: asbd, deviceRate: nominal)
        guard let format = AVAudioFormat(streamDescription: &asbd) else {
            throw CaptureError.coreAudio("Reading the microphone format", -1)
        }
        let live = LiveFormat(asbd)
        let cont = continuation
        try CA.check(AudioDeviceCreateIOProcIDWithBlock(&procID, dev, ioQueue) { _, input, inputTime, _, _ in
            if input.pointee.mNumberBuffers > 0, let f = live.format(for: input, at: inputTime),
               let b = copyBuffer(input, format: f) { cont.yield(b) }
        }, "Opening the microphone")
        let st = AudioDeviceStart(dev, procID)
        if st != noErr {
            if let p = procID { AudioDeviceDestroyIOProcID(dev, p) }
            procID = nil
            throw CaptureError.coreAudio("Starting the microphone", st)
        }
        deviceID = dev
        currentUID = uid
        rate = nominal
        lastFormat = "\(format.sampleRate) Hz \(format.channelCount) ch"
    }

    /// On the control queue.
    private func close() {
        if deviceID != kAudioObjectUnknown, let p = procID {
            AudioDeviceStop(deviceID, p)
            AudioDeviceDestroyIOProcID(deviceID, p)
        }
        procID = nil
        deviceID = AudioObjectID(kAudioObjectUnknown)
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
        timer?.cancel()
        close()
        continuation.finish()
        restartContinuation.finish()
    }
}
