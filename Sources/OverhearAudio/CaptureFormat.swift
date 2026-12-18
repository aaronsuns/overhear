import CoreAudio

enum CaptureFormat {
    /// The format the capture callback really delivers. A process tap reports the system mix
    /// rate, but the aggregate device runs at its main device's rate (24 kHz for AirPods in a
    /// call); the buffers arrive at the device rate.
    static func effective(tap: AudioStreamBasicDescription, deviceRate: Float64) -> AudioStreamBasicDescription {
        var f = tap
        if deviceRate > 0 { f.mSampleRate = deviceRate }
        return f
    }
}

import AVFoundation

/// The format of a live capture stream, with its sample rate taken from measurement
/// (`RateEstimator`) rather than from the device's label.
final class LiveFormat: @unchecked Sendable {
    private var asbd: AudioStreamBasicDescription
    private let estimator: RateEstimator
    private var cache: [Double: AVAudioFormat] = [:]

    init(_ asbd: AudioStreamBasicDescription) {
        self.asbd = asbd
        estimator = RateEstimator(label: asbd.mSampleRate)
    }

    /// The format for this callback's buffer list, called on the IO queue only.
    func format(for list: UnsafePointer<AudioBufferList>, at time: UnsafePointer<AudioTimeStamp>) -> AVAudioFormat? {
        let bytes = Int(list.pointee.mBuffers.mDataByteSize)
        let frames = asbd.mBytesPerFrame > 0 ? bytes / Int(asbd.mBytesPerFrame) : 0
        var rate = estimator.rate
        if time.pointee.mFlags.contains(.hostTimeValid), frames > 0 {
            let seconds = Double(AudioConvertHostTimeToNanos(time.pointee.mHostTime)) / 1e9
            rate = estimator.add(frames: frames, hostSeconds: seconds)
        }
        if let f = cache[rate] { return f }
        var d = asbd
        d.mSampleRate = rate
        let f = AVAudioFormat(streamDescription: &d)
        cache[rate] = f
        return f
    }
}
