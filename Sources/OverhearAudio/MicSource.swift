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
    public var currentUID: String? { uidBox.get() }
    /// The last error from (re)starting capture (for diagnostics).
    public var lastError: String? { errorBox.get() }
    public var lastFormat: String? { formatBox.get() }
    public var problem: String? { problemBox.get() }

    private let uidBox = Locked<String?>(nil)
    private let errorBox = Locked<String?>(nil)
    private let formatBox = Locked<String?>(nil)
    private let problemBox = Locked<String?>(nil)
    private let callbacks = Locked(0)
    private var health = CaptureHealth()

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
            let fallback = CA.defaultInputDeviceUID()
            guard let uid = wanted() ?? fallback else { throw CaptureError.noInputDevice }
            do {
                try open(uid)
            } catch {
                // The chosen mic is missing or broken: record from the default one instead.
                guard let fallback, fallback != uid else { throw error }
                try open(fallback)
            }
            health.reset(now: uptime())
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

    /// On the control queue: the mic the settings or the meeting app point at, if it exists.
    private func wanted() -> String? {
        if let d = deviceUID, Self.deviceID(forUID: d) != nil { return d }
        guard deviceUID == nil, !followBundleIDs.isEmpty else { return nil }
        return AudioProcesses.inputDeviceUID(of: AudioProcesses.objects(for: followBundleIDs))
    }

    /// On the control queue, every 2 s: follow the meeting app's mic, move off a mic that has
    /// gone away, and reopen when the device's rate changed or its callbacks stopped.
    private func check() {
        let fallback = CA.defaultInputDeviceUID()
        let current = uidBox.get()
        var target = current
        if let next = DeviceFollower.nextDevice(current: current, observed: wanted(), fallback: fallback,
                                                isAvailable: { Self.deviceID(forUID: $0) != nil }) {
            target = next
        }
        let nowRate: Float64 = deviceID == kAudioObjectUnknown ? 0
            : CA.value(deviceID, kAudioDevicePropertyNominalSampleRate, default: 0)
        let stalled = procID != nil && health.check(callbacks: callbacks.get(), now: uptime()) == .stalled
        guard let uid = target ?? fallback,
              uid != current || nowRate != rate || procID == nil || stalled
        else {
            if procID != nil { problemBox.set(nil) }
            return
        }
        close()
        for candidate in [uid, fallback].compactMap({ $0 }) {
            do {
                try open(candidate)
                health.reset(now: uptime())
                errorBox.set(nil)
                problemBox.set(stalled ? "The microphone went quiet and was restarted" : nil)
                restartContinuation.yield()
                return
            } catch {
                errorBox.set("\(error)")
            }
        }
        problemBox.set("The microphone isn't working; trying again")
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
        let count = callbacks
        try CA.check(AudioDeviceCreateIOProcIDWithBlock(&procID, dev, ioQueue) { _, input, inputTime, _, _ in
            count.update { $0 += 1 }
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
        uidBox.set(uid)
        rate = nominal
        formatBox.set("\(format.sampleRate) Hz \(format.channelCount) ch")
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
