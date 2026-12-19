import AVFoundation

/// Turns a finished track file into a small AAC file: speech quality, about 15 MB an hour,
/// still good enough to transcribe again with a better model.
public enum AudioCompressor {
    public static let bitRate = 32_000

    /// Writes `source` (any format AVAudioFile reads) as mono AAC at `destination`.
    /// The destination appears only when complete; `source` is left alone.
    public static func compress(_ source: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let partial = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).partial.m4a")
        try? FileManager.default.removeItem(at: partial)
        do {
            // Scoped so the output file is closed (and its index written) before the move.
            do {
                let output = try AVAudioFile(forWriting: partial, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: bitRate,
                ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                while input.framePosition < input.length {
                    try input.read(into: buffer)
                    if buffer.frameLength == 0 { break }
                    try output.write(from: buffer)
                }
            }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: partial, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }
}
