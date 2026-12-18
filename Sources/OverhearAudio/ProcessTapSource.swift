import AVFoundation
import CoreAudio
import Foundation

/// Records what the meeting app plays, through a Core Audio process tap. The app's own audio
/// is not changed (the tap is private and unmuted), so the meeting is not affected.
///
/// The tap must run on the device the app plays to (headphones chosen in the app, for
/// example), or it delivers silence. The app reports that device only while it plays, so the
/// source checks every 2 s and moves the tap when the device or the app's processes change.
///
/// If none of the configured apps has an audio process, it taps all system output except
/// this app, and `isSystemWide` is true.
public final class ProcessTapSource: CaptureSource, @unchecked Sendable {
    public let bundleIDs: [String]
    public private(set) var isSystemWide = false
    /// Tap format rate and the capture device's actual rate (for diagnostics).
    public private(set) var rates: String?
    /// The output device the tap runs on (for diagnostics).
    public private(set) var outputDeviceUID: String?
    public let buffers: AsyncStream<AVAudioPCMBuffer>
    public let restarts: AsyncStream<Void>
    private let continuation: AsyncStream<AVAudioPCMBuffer>.Continuation
    private let restartContinuation: AsyncStream<Void>.Continuation
    private let ioQueue = DispatchQueue(label: "overhear.tap.io", qos: .userInitiated)
    private let control = DispatchQueue(label: "overhear.tap.control")
    private var timer: DispatchSourceTimer?

    private var targets: [AudioObjectID] = []
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    public init(bundleIDs: [String]) {
        self.bundleIDs = bundleIDs
        (buffers, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(500))
        (restarts, restartContinuation) = AsyncStream.makeStream()
    }

    public func start() throws {
        try control.sync {
            targets = AudioProcesses.objects(for: bundleIDs)
            isSystemWide = targets.isEmpty
            let device = isSystemWide ? CA.defaultOutputDeviceUID()
                : AudioProcesses.outputDeviceUID(of: targets) ?? CA.defaultOutputDeviceUID()
            try build(device: device)
        }
        let t = DispatchSource.makeTimerSource(queue: control)
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { [weak self] in self?.follow() }
        t.resume()
        timer = t
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        control.sync { teardown() }
        continuation.finish()
        restartContinuation.finish()
    }

    /// On the control queue: move the tap if the app's device or processes changed.
    private func follow() {
        let observed: String?
        var newTargets = targets
        if isSystemWide {
            observed = CA.defaultOutputDeviceUID()
        } else {
            newTargets = AudioProcesses.objects(for: bundleIDs)
            observed = AudioProcesses.outputDeviceUID(of: newTargets)
        }
        let next = DeviceFollower.nextDevice(current: outputDeviceUID, observed: observed,
                                             fallback: CA.defaultOutputDeviceUID())
        guard next != nil || Set(newTargets) != Set(targets), !newTargets.isEmpty || isSystemWide else { return }
        targets = newTargets
        teardown()
        do {
            try build(device: next ?? outputDeviceUID)
            restartContinuation.yield()
        } catch {
            // Try again on the next check.
        }
    }

    /// On the control queue.
    private func build(device: String?) throws {
        let desc: CATapDescription
        if isSystemWide {
            desc = CATapDescription(stereoGlobalTapButExcludeProcesses: AudioProcesses.ownObject().map { [$0] } ?? [])
        } else {
            desc = CATapDescription(stereoMixdownOfProcesses: targets)
        }
        desc.uuid = UUID()
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        desc.name = "overhear"

        try CA.check(AudioHardwareCreateProcessTap(desc, &tapID), "Creating the audio tap")

        var agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "overhear tap",
            kAudioAggregateDeviceUIDKey: "overhear-tap-" + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString],
            ],
        ]
        outputDeviceUID = device
        if let out = device {
            agg[kAudioAggregateDeviceMainSubDeviceKey] = out
            agg[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: out]]
        }
        do {
            try CA.check(AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggregateID), "Creating the capture device")
            var asbd: AudioStreamBasicDescription = CA.value(tapID, kAudioTapPropertyFormat, default: AudioStreamBasicDescription())
            let devRate: Float64 = CA.value(aggregateID, kAudioDevicePropertyNominalSampleRate, default: 0)
            rates = "tap \(asbd.mSampleRate) Hz, device \(devRate) Hz"
            asbd = CaptureFormat.effective(tap: asbd, deviceRate: devRate)
            guard AVAudioFormat(streamDescription: &asbd) != nil else {
                throw CaptureError.coreAudio("Reading the tap format", -1)
            }
            let live = LiveFormat(asbd)
            let cont = continuation
            try CA.check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue) { _, input, inputTime, _, _ in
                if let format = live.format(for: input, at: inputTime),
                   let b = copyBuffer(input, format: format) { cont.yield(b) }
            }, "Starting the capture")
            try CA.check(AudioDeviceStart(aggregateID, procID), "Starting the capture device")
        } catch {
            teardown()
            throw error
        }
    }

    /// On the control queue.
    private func teardown() {
        if aggregateID != kAudioObjectUnknown {
            if let p = procID {
                AudioDeviceStop(aggregateID, p)
                AudioDeviceDestroyIOProcID(aggregateID, p)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    deinit {
        timer?.cancel()
        teardown()
        continuation.finish()
        restartContinuation.finish()
    }
}
