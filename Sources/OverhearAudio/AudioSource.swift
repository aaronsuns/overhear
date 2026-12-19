import AVFoundation
@_exported import OverhearCore

/// A live audio input (the meeting app's output, or the microphone).
public protocol CaptureSource: AnyObject, Sendable {
    /// Audio as it arrives, in the source's own format.
    var buffers: AsyncStream<AVAudioPCMBuffer> { get }
    /// Yields each time the source restarted itself (for example after a device change).
    var restarts: AsyncStream<Void> { get }
    /// True when recording all system audio rather than one app's.
    var isSystemWide: Bool { get }
    /// What is wrong with capture right now, in words for the user; nil when it works.
    var problem: String? { get }
    func start() throws
    /// Stops capture and ends `buffers`. A source is used for one recording only.
    func stop()
}

public enum CaptureError: Error, CustomStringConvertible {
    case coreAudio(String, OSStatus)
    case noInputDevice

    public var description: String {
        switch self {
        case let .coreAudio(what, status): return "\(what) failed (Core Audio error \(status))"
        case .noInputDevice: return "No microphone found"
        }
    }
}

/// Copies an audio buffer list that Core Audio will reuse into a buffer we own.
func copyBuffer(_ list: UnsafePointer<AudioBufferList>, format: AVAudioFormat) -> AVAudioPCMBuffer? {
    guard let view = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list, deallocator: nil),
          let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: view.frameLength)
    else { return nil }
    copy.frameLength = view.frameLength
    let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: view.audioBufferList))
    let dst = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
    for i in 0..<min(src.count, dst.count) {
        guard let s = src[i].mData, let d = dst[i].mData else { continue }
        let n = min(src[i].mDataByteSize, dst[i].mDataByteSize)
        memcpy(d, s, Int(n))
        dst[i].mDataByteSize = n
    }
    return copy
}

