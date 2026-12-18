import AVFoundation
import Foundation
import Testing
@testable import OverhearASR
@testable import OverhearCore

// These tests run the real speech model. They download it (about 600 MB) the first time,
// so they only run when OVERHEAR_MODEL_TESTS=1. Fixtures come from scripts/make-fixtures.sh.
private let modelTests = ProcessInfo.processInfo.environment["OVERHEAR_MODEL_TESTS"] == "1"

private func fixture(_ name: String) throws -> AVAudioPCMBuffer {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
    let f = try AVAudioFile(forReading: url)
    let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
    try f.read(into: b)
    return b
}

/// Feeds the clip in 0.5 s buffers, finishes, and returns the final segments.
private func transcribe(_ name: String) async throws -> (segments: [Segment], duration: Double) {
    let audio = try fixture(name)
    let models = try await ModelStore.loadParakeetV3 { _ in }
    let t = ParakeetTranscriber(models: models)
    try await t.start(track: .others, meetingStart: Date())
    let collector = Task {
        var out: [Segment] = []
        for await s in t.segments where s.isFinal { out.append(s) }
        return out
    }
    let step = 8_000
    var i = 0
    while i < Int(audio.frameLength) {
        let n = min(step, Int(audio.frameLength) - i)
        let b = AVAudioPCMBuffer(pcmFormat: audio.format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        memcpy(b.floatChannelData![0], audio.floatChannelData![0] + i, n * 4)
        await t.feed(b)
        i += n
    }
    try await t.finish()
    return (await collector.value, Double(audio.frameLength) / 16_000)
}

@Suite(.serialized, .enabled(if: modelTests)) struct ParakeetTranscriberTests {

@Test func transcribesEnglishFixture() async throws {
    let text = try await transcribe("en-two-sentences.wav").segments.map(\.text).joined(separator: " ").lowercased()
    #expect(text.contains("friday"))
    #expect(text.contains("pull request"))
}

@Test func transcribesSwedishFixture() async throws {
    let text = try await transcribe("sv-two-sentences.wav").segments.map(\.text).joined(separator: " ").lowercased()
    #expect(text.contains("mötet"))
    #expect(text.contains("nästa vecka"))
}

@Test func segmentStartsAreMonotonicAndWithinAudio() async throws {
    let r = try await transcribe("en-two-sentences.wav")
    #expect(!r.segments.isEmpty)
    let starts = r.segments.map(\.start)
    #expect(starts.allSatisfy { $0 >= 0 && $0 <= r.duration })
    #expect(starts == starts.sorted())
}


@Test func longClipIsConfirmedWhileStreaming() async throws {
    let r = try await transcribe("en-long.wav")
    #expect(r.segments.count >= 2)                       // confirmed during the stream, not only at the end
    let text = r.segments.map(\.text).joined(separator: " ").lowercased()
    for word in ["release", "export format", "budget", "wednesday", "migration", "dashboards"] {
        #expect(text.contains(word), "missing \(word)")
    }
    #expect(r.segments.first!.start < 5)
    #expect(r.segments.last!.start > 15)
    let starts = r.segments.map(\.start)
    #expect(starts == starts.sorted())
}
}
