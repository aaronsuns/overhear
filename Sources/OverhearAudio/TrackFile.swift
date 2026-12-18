import AVFoundation

/// One track's audio on disk: CAF, 16 kHz mono Float32.
///
/// Written by hand rather than through AVAudioFile, which holds seconds of audio in memory:
/// the data chunk is declared with unknown size (-1, "runs to end of file"), so every
/// write goes straight to the file and a crash keeps everything written so far readable.
public final class TrackFile: @unchecked Sendable {
    public let url: URL
    private var handle: FileHandle?

    public init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.header().write(to: url, options: .withoutOverwriting)
        handle = try FileHandle(forWritingTo: url)
        try handle?.seekToEnd()
    }

    public func write(_ buffer: AVAudioPCMBuffer) throws {
        guard let h = handle, buffer.frameLength > 0, let p = buffer.floatChannelData?[0] else { return }
        // CAF stores big-endian unless flagged little-endian; we flag little-endian in the header.
        try h.write(contentsOf: Data(bytes: p, count: Int(buffer.frameLength) * 4))
    }

    public func close() {
        try? handle?.synchronize()
        try? handle?.close()
        handle = nil
    }

    static func header() -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
        func i64(_ v: Int64) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
        func f64(_ v: Double) { withUnsafeBytes(of: v.bitPattern.bigEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("caff".utf8)); u16(1); u16(0)
        // Audio description chunk.
        d.append(contentsOf: Array("desc".utf8)); i64(32)
        f64(16_000)                                  // sample rate
        d.append(contentsOf: Array("lpcm".utf8))     // format
        u32(1 | 2)                                    // float, little-endian
        u32(4); u32(1); u32(1); u32(32)               // bytes/packet, frames/packet, channels, bits
        // Data chunk of unknown size, then the edit count.
        d.append(contentsOf: Array("data".utf8)); i64(-1); u32(0)
        return d
    }
}
