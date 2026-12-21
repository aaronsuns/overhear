import AVFoundation

/// Converts any PCM buffer to 16 kHz mono Float32, the format the speech models take.
/// Keeps converter state between calls so a continuous stream stays continuous; the
/// converter holds back about 60 ms, which `flush()` releases at the end of a stream.
public final class Resampler: @unchecked Sendable {
    // AVAudioFormat is immutable, but SDKs before macOS 26 don't mark it Sendable.
    nonisolated(unsafe) public static let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    public init() {}

    public func to16kMono(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        if inputFormat != input.format {
            inputFormat = input.format
            converter = AVAudioConverter(from: input.format, to: Self.format)
            // Mix all channels together instead of keeping only the first.
            converter?.downmix = true
            converter?.primeMethod = .none
        }
        let once = FeedOnce(input)
        return drain(capacityHint: Double(input.frameLength) * Self.format.sampleRate / input.format.sampleRate) { _, status in
            once.next(status)
        }
    }

    /// Returns the audio still held inside the converter and resets it.
    public func flush() -> AVAudioPCMBuffer {
        let out = drain(capacityHint: 2048) { _, status in
            status.pointee = .endOfStream
            return nil
        }
        converter?.reset()
        return out
    }

    private func drain(capacityHint: Double, input: @escaping AVAudioConverterInputBlock) -> AVAudioPCMBuffer {
        let result = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(capacityHint) + 4096)!
        guard let converter else { return result }
        while true {
            let chunk = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: 4096)!
            var err: NSError?
            let st = converter.convert(to: chunk, error: &err, withInputFrom: input)
            let n = Int(chunk.frameLength)
            if n > 0 {
                if result.frameLength + chunk.frameLength > result.frameCapacity { break }
                memcpy(result.floatChannelData![0] + Int(result.frameLength), chunk.floatChannelData![0], n * 4)
                result.frameLength += chunk.frameLength
            }
            if n == 0 || st != .haveData { break }
        }
        return result
    }
}

/// Hands the converter one buffer, then reports "no data for now".
/// The converter calls the input block synchronously, inside `convert`.
private final class FeedOnce: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(_ b: AVAudioPCMBuffer) { buffer = b }
    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        guard let b = buffer else {
            status.pointee = .noDataNow
            return nil
        }
        buffer = nil
        status.pointee = .haveData
        return b
    }
}
