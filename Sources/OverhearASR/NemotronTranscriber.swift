@preconcurrency import AVFoundation
import FluidAudio
import Foundation
import OverhearCore

/// Live transcription of one track with the streaming Nemotron model (about 2 s latency).
///
/// The model emits words as it goes and does not revise them, so a sentence becomes final as
/// soon as it ends: at . ? ! or after a pause. The unfinished sentence is the pending text.
public actor NemotronTranscriber: Transcriber {
    /// A pause this long between two words ends a segment even without punctuation.
    static let pauseSeconds: TimeInterval = 1.2

    public nonisolated let segments: AsyncStream<Segment>
    private let continuation: AsyncStream<Segment>.Continuation
    private let engine: NemotronModel
    private var manager: StreamingUnifiedAsrManager?
    private var track: Track = .others
    private var offset: TimeInterval = 0
    private var words: [WordTiming] = []

    public init(engine: NemotronModel) {
        self.engine = engine
        (segments, continuation) = AsyncStream.makeStream()
    }

    public func start(track: Track, meetingStart: Date) async throws {
        self.track = track
        manager = try await engine.makeManager()
        offset = Date().timeIntervalSince(meetingStart)
    }

    public func feed(_ buffer: AVAudioPCMBuffer) async {
        guard let m = manager else { return }
        do {
            try await m.appendAudio(buffer)
            try await m.processBufferedAudio()
        } catch {
            return
        }
        take(await m.consumeWordTimings(), final: false)
    }

    public func finish() async throws {
        if let m = manager {
            _ = try await m.finish()
            take(await m.consumeWordTimings(), final: true)
            await m.cleanup()
            manager = nil
        }
        continuation.finish()
    }

    private func take(_ new: [WordTiming], final: Bool) {
        for w in new {
            if let last = words.last, w.startTime - last.endTime >= Self.pauseSeconds { emit() }
            words.append(w)
            if let c = w.word.trimmingCharacters(in: .whitespaces).last, ".?!".contains(c) { emit() }
        }
        if final {
            emit()
        } else if !words.isEmpty {
            continuation.yield(Segment(track: track, start: offset + words[0].startTime, text: text(), isFinal: false))
        }
    }

    private func emit() {
        guard !words.isEmpty else { return }
        let t = text()
        let start = offset + words[0].startTime
        words.removeAll()
        if !t.isEmpty { continuation.yield(Segment(track: track, start: start, text: t, isFinal: true)) }
    }

    private func text() -> String {
        words.map { $0.word.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
