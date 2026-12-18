@preconcurrency import AVFoundation
import FluidAudio
import Foundation
import OverhearCore

/// Live transcription of one track with Parakeet through FluidAudio's sliding-window manager.
///
/// FluidAudio keeps a growing confirmed transcript and a volatile tail; when a window is
/// confirmed, the previous tail joins the confirmed text. Each time the confirmed text grows,
/// the new part is emitted as a final segment, starting where that tail's first token started.
public actor ParakeetTranscriber: Transcriber {
    public nonisolated let segments: AsyncStream<Segment>
    private let continuation: AsyncStream<Segment>.Continuation
    private let models: AsrModels
    private var manager: SlidingWindowAsrManager?
    private var updatesTask: Task<Void, Never>?
    private var track: Track = .others
    private var offset: TimeInterval = 0          // stream start relative to meeting start
    private var emittedConfirmed = ""
    private var volatileText = ""
    private var volatileStart: TimeInterval?

    public init(models: AsrModels) {
        self.models = models
        (segments, continuation) = AsyncStream.makeStream()
    }

    public func start(track: Track, meetingStart: Date) async throws {
        self.track = track
        offset = Date().timeIntervalSince(meetingStart)
        let m = SlidingWindowAsrManager(config: .streaming)
        try await m.loadModels(models)
        try await m.startStreaming(source: track == .me ? .microphone : .system)
        manager = m
        let updates = await m.transcriptionUpdates
        updatesTask = Task { [weak self] in
            for await u in updates { await self?.handle(u) }
        }
    }

    public func feed(_ buffer: AVAudioPCMBuffer) async {
        await manager?.streamAudio(buffer)
    }

    public func finish() async throws {
        guard let m = manager else {
            continuation.finish()
            return
        }
        let full = try await m.finish()
        updatesTask?.cancel()
        emitConfirmed(upTo: full)
        await m.cleanup()
        manager = nil
        continuation.finish()
    }

    private func handle(_ u: SlidingWindowTranscriptionUpdate) {
        let firstTokenStart = u.tokenTimings.first.map { offset + $0.startTime }
        // The old tail was promoted to confirmed: emit it before tracking the new tail.
        let tailBefore = volatileStart
        if u.confirmedTranscript.count > emittedConfirmed.count {
            volatileStart = tailBefore
            emitConfirmed(upTo: u.confirmedTranscript)
            volatileStart = nil
        }
        if u.volatileTranscript != volatileText {
            if volatileText.isEmpty || volatileStart == nil { volatileStart = firstTokenStart }
            volatileText = u.volatileTranscript
        }
        if !volatileText.isEmpty {
            continuation.yield(Segment(track: track, start: volatileStart ?? offset, text: volatileText, isFinal: false))
        }
    }

    private var lastStart: TimeInterval = 0

    private func emitConfirmed(upTo confirmed: String) {
        guard confirmed.count > emittedConfirmed.count else { return }
        let delta: String
        if confirmed.hasPrefix(emittedConfirmed) {
            delta = String(confirmed.dropFirst(emittedConfirmed.count))
        } else {
            delta = confirmed
        }
        emittedConfirmed = confirmed
        volatileText = ""
        let text = delta.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let start = max(volatileStart ?? lastStart, lastStart)
        lastStart = start
        continuation.yield(Segment(track: track, start: start, text: text, isFinal: true))
    }
}
