@preconcurrency import AVFoundation
import FluidAudio
import Foundation
import OverhearCore

/// Live transcription of one track with the streaming Nemotron model (about 2 s latency).
///
/// The model emits words as it goes and does not revise them, so a sentence becomes final as
/// soon as it ends: at . ? ! or after a pause. The unfinished sentence is the pending text.
public actor NemotronTranscriber: Transcriber {
    public nonisolated let segments: AsyncStream<Segment>
    private let continuation: AsyncStream<Segment>.Continuation
    private let engine: NemotronModel
    private var manager: StreamingUnifiedAsrManager?
    private var track: Track = .others
    private var offset: TimeInterval = 0
    private var builder = SentenceBuilder()
    private var audioSeconds: TimeInterval = 0

    public init(engine: NemotronModel) {
        self.engine = engine
        (segments, continuation) = AsyncStream.makeStream()
    }

    public func start(track: Track) async throws {
        self.track = track
        manager = try await engine.makeManager()
    }

    public func feed(_ buffer: AVAudioPCMBuffer) async {
        guard let m = manager else { return }
        do {
            audioSeconds += Double(buffer.frameLength) / buffer.format.sampleRate
            try await m.appendAudio(buffer)
            try await m.processBufferedAudio()
        } catch {
            return
        }
        take(await m.consumeTokenTimings(), final: false)
    }

    public func finish() async throws {
        // Whatever happens, end the stream: the controller waits for it.
        defer { continuation.finish() }
        if let m = manager {
            _ = try await m.finish()
            take(await m.consumeTokenTimings(), final: true)
            await m.cleanup()
            manager = nil
        }
    }

    // Raw pieces, not FluidAudio's words: its grouping restarts at every batch, which split
    // words that straddle two batches ("record ing").
    private func take(_ tokens: [TokenTiming], final: Bool) {
        var done: [SentenceBuilder.Sentence] = []
        for t in tokens { done += builder.add(token: t.token, start: t.startTime, end: t.endTime) }
        done += final ? builder.flush() : builder.idle(audioTime: audioSeconds)
        for s in done {
            continuation.yield(Segment(track: track, start: offset + s.start, end: offset + s.end, text: s.text, isFinal: true))
        }
        if !final, !tokens.isEmpty, let text = builder.pendingText, let start = builder.pendingStart {
            continuation.yield(Segment(track: track, start: offset + start, text: text, isFinal: false))
        }
    }
}
