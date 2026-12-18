import AVFoundation
import Foundation
import Testing
@testable import OverhearASR
@testable import OverhearCore

private let modelTests = ProcessInfo.processInfo.environment["OVERHEAR_MODEL_TESTS"] == "1"

private func load(_ name: String) throws -> AVAudioPCMBuffer {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    let f = try AVAudioFile(forReading: url)
    let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try f.read(into: b)
    return b
}

/// Feeds the clip in 0.1 s buffers. `realTime` sleeps between buffers like live audio.
/// Returns final segments with the wall-clock time each arrived.
private func run(_ name: String, realTime: Bool = false)
    async throws -> (finals: [(seg: Segment, at: Double)], firstPendingAt: Double?, duration: Double)
{
    let audio = try load(name)
    let t = NemotronTranscriber(engine: try await ModelStore.loadNemotronStreaming { _ in })
    let t0 = Date()
    try await t.start(track: .others, meetingStart: t0)
    let collector = Task {
        var finals: [(Segment, Double)] = []
        var firstPending: Double?
        for await s in t.segments {
            let at = Date().timeIntervalSince(t0)
            if s.isFinal { finals.append((s, at)) } else if firstPending == nil { firstPending = at }
        }
        return (finals, firstPending)
    }
    var i = 0
    while i < Int(audio.frameLength) {
        let n = min(1_600, Int(audio.frameLength) - i)
        let b = AVAudioPCMBuffer(pcmFormat: audio.format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        memcpy(b.floatChannelData![0], audio.floatChannelData![0] + i, n * 4)
        await t.feed(b)
        i += n
        if realTime {
            // Keep to the audio's own clock, like a live source.
            let due = t0.addingTimeInterval(Double(i) / 16_000).timeIntervalSinceNow
            if due > 0 { try await Task.sleep(nanoseconds: UInt64(due * 1e9)) }
        }
    }
    try await t.finish()
    let (finals, firstPending) = await collector.value
    return (finals.map { (seg: $0.0, at: $0.1) }, firstPending, Double(audio.frameLength) / 16_000)
}

@Suite(.serialized, .enabled(if: modelTests)) struct NemotronTranscriberTests {
    @Test func englishText() async throws {
        let text = try await run("en-two-sentences.wav").finals.map(\.seg.text).joined(separator: " ").lowercased()
        #expect(text.contains("friday"))
        #expect(text.contains("pull request"))
    }

    @Test func swedishText() async throws {
        let text = try await run("sv-two-sentences.wav").finals.map(\.seg.text).joined(separator: " ").lowercased()
        #expect(text.contains("mötet"))
        #expect(text.contains("nästa vecka"))
    }

    @Test func oneFinalPerSentenceWithStarts() async throws {
        let r = try await run("en-long.wav")
        #expect(r.finals.count >= 8)       // the clip has 12 sentences
        let starts = r.finals.map(\.seg.start)
        #expect(starts == starts.sorted())
        #expect(starts.first! < 2)
        #expect(starts.last! > 28 && starts.last! < r.duration)
    }

    @Test func liveLatency() async throws {
        let r = try await run("en-long.wav", realTime: true)
        #expect(r.firstPendingAt != nil && r.firstPendingAt! < 4)
        // A sentence is final within 4 s of when it ended (the next sentence's start).
        for (f, next) in zip(r.finals, r.finals.dropFirst()) {
            #expect(f.at - next.seg.start < 4, "late by \(f.at - next.seg.start) s: \(f.seg.text)")
        }
    }
}
