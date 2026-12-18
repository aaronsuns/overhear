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
