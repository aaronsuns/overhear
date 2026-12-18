import AVFoundation
import CoreAudio
import Foundation

/// Records what the meeting app plays, through a Core Audio process tap. The app's own audio
/// is not changed (the tap is private and unmuted), so the meeting is not affected.
///
/// If none of the configured apps has an audio process, it taps all system output except
/// this app, and `isSystemWide` is true.
public final class ProcessTapSource: CaptureSource, @unchecked Sendable {
    public let bundleIDs: [String]
    public private(set) var isSystemWide = false
    public let buffers: AsyncStream<AVAudioPCMBuffer>
    public let restarts: AsyncStream<Void>
    private let continuation: AsyncStream<AVAudioPCMBuffer>.Continuation
    private let restartContinuation: AsyncStream<Void>.Continuation
    private let queue = DispatchQueue(label: "overhear.tap", qos: .userInitiated)

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    public init(bundleIDs: [String]) {
        self.bundleIDs = bundleIDs
        (buffers, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(500))
        (restarts, restartContinuation) = AsyncStream.makeStream()
    }

    public func start() throws {
        let targets = AudioProcesses.objects(for: bundleIDs)
        let desc: CATapDescription
        if targets.isEmpty {
            isSystemWide = true
            desc = CATapDescription(stereoGlobalTapButExcludeProcesses: AudioProcesses.ownObject().map { [$0] } ?? [])
        } else {
            isSystemWide = false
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
        if let out = CA.defaultOutputDeviceUID() {
            agg[kAudioAggregateDeviceMainSubDeviceKey] = out
            agg[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: out]]
        }
        try CA.check(AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggregateID), "Creating the capture device")

        var asbd: AudioStreamBasicDescription = CA.value(tapID, kAudioTapPropertyFormat, default: AudioStreamBasicDescription())
        guard let format = AVAudioFormat(streamDescription: &asbd) else {
            stop()
            throw CaptureError.coreAudio("Reading the tap format", -1)
        }
        let cont = continuation
        try CA.check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { _, input, _, _, _ in
            if let b = copyBuffer(input, format: format) { cont.yield(b) }
        }, "Starting the capture")
        try CA.check(AudioDeviceStart(aggregateID, procID), "Starting the capture device")
    }

    public func stop() {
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
        continuation.finish()
        restartContinuation.finish()
    }

    deinit {
        stop()
        continuation.finish()
    }
}
