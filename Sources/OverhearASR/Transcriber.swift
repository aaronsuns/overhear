import AVFoundation
import OverhearCore

/// Live speech-to-text for one track.
public protocol Transcriber: Sendable {
    /// Pending (isFinal false) and final segments, with `start` in seconds from meeting start.
    var segments: AsyncStream<Segment> { get }
    func start(track: Track, meetingStart: Date) async throws
    /// 16 kHz mono Float32 audio.
    func feed(_ buffer: AVAudioPCMBuffer) async
    /// Transcribes what is left, emits the last final segment and ends `segments`.
    func finish() async throws
}
