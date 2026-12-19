import AVFoundation
import OverhearCore

/// Live speech-to-text for one track.
public protocol Transcriber: Sendable {
    /// Pending (isFinal false) and final segments, with `start` in seconds of the track's audio
    /// (its first sample is 0; the controller keeps tracks on the wall clock).
    var segments: AsyncStream<Segment> { get }
    func start(track: Track) async throws
    /// 16 kHz mono Float32 audio.
    func feed(_ buffer: AVAudioPCMBuffer) async
    /// Transcribes what is left, emits the last final segment and ends `segments`.
    func finish() async throws
}
