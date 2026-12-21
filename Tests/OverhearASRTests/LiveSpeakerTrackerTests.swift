import FluidAudio
import Foundation
import Testing
@testable import OverhearASR
@testable import OverhearCore

// Runs the real models (Sortformer and the speaker embedder); downloads them the first time.
private let modelTests = ProcessInfo.processInfo.environment["OVERHEAR_MODEL_TESTS"] == "1"

private func fixture(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
}

/// Streams a file in 0.1 s pieces, as live audio arrives, and collects every event.
private func stream(_ tracker: LiveSpeakerTracker, _ file: String) async throws -> [LiveSpeakerEvent] {
    let (live, atEnd) = try await streamSplit(tracker, file)
    return live + atEnd
}

/// The events that came while feeding, and those from `finish`.
private func streamSplit(_ tracker: LiveSpeakerTracker, _ file: String) async throws
    -> (live: [LiveSpeakerEvent], atEnd: [LiveSpeakerEvent])
{
    let samples = try AudioConverter().resampleAudioFile(fixture(file))
    var events: [LiveSpeakerEvent] = []
    var i = 0
    while i < samples.count {
        events += await tracker.feed(Array(samples[i..<min(i + 1600, samples.count)]))
        i += 1600
    }
    return (events, await tracker.finish())
}

private func turns(_ events: [LiveSpeakerEvent]) -> [SpeakerTurn] {
    events.flatMap { if case let .turns(t) = $0 { return t } else { return [] } }
}

@Test(.enabled(if: modelTests)) func twoVoicesGiveTwoSlots() async throws {
    let tracker = LiveSpeakerTracker(library: VoiceLibrary(), myName: "Me")
    try await tracker.load()
    let t = turns(try await stream(tracker, "en-two-voices.wav")).filter { $0.end - $0.start >= 1 }
    for x in t { print(x) }
    // Daniel 0–4.9 s, Samantha 5.6–9.5 s, Daniel 10.2–15 s, Samantha 15.7–20 s.
    var s = LiveSpeakers()
    s.add(t)
    let labels = [(1.0, 4.0), (6.0, 9.0), (11.0, 14.0), (16.0, 19.0)].map { s.label(start: $0.0, end: $0.1) }
    #expect(labels == ["Speaker 1", "Speaker 2", "Speaker 1", "Speaker 2"])
}

@Test(.enabled(if: modelTests)) func namedVoiceNamedLive() async throws {
    let pass = FinalPass()
    let daniel = try await pass.diarize(fixture("en-long.wav")).voices.values.first!
    var library = VoiceLibrary()
    library.learn(name: "Daniel", source: "en-long/Speaker 1", embedding: daniel)
    let tracker = LiveSpeakerTracker(library: library, myName: "Me")
    try await tracker.load()
    let (live, atEnd) = try await streamSplit(tracker, "en-two-voices.wav")
    let events = live + atEnd
    // Named while the audio was still coming in (at 20 s of the 20.4 s file), not at the end.
    let named = live.compactMap { if case let .named(slot, name) = $0 { return (slot, name) } else { return nil } }
    #expect(named.count == 1)
    #expect(named.first?.1 == "Daniel")
    // The named slot is the one that spoke first (Daniel).
    let first = turns(events).first { $0.end - $0.start >= 1 }
    #expect(named.first?.0 == first?.speaker)
}

@Test(.enabled(if: modelTests)) func myNameNeverGivenLive() async throws {
    let pass = FinalPass()
    let daniel = try await pass.diarize(fixture("en-long.wav")).voices.values.first!
    var library = VoiceLibrary()
    library.learn(name: "Me", source: "x/Speaker 1", embedding: daniel)
    let tracker = LiveSpeakerTracker(library: library, myName: "Me")
    try await tracker.load()
    let events = try await stream(tracker, "en-two-voices.wav")
    #expect(!events.contains { if case .named = $0 { return true } else { return false } })
    #expect(!events.contains { if case .voice = $0 { return true } else { return false } })
}

@Test(.enabled(if: modelTests)) func stretchesAreMatchedByVoiceWhileStreaming() async throws {
    let pass = FinalPass()
    let daniel = try await pass.diarize(fixture("en-long.wav")).voices.values.first!
    var library = VoiceLibrary()
    library.learn(name: "Daniel", source: "en-long/Speaker 1", embedding: daniel)
    let tracker = LiveSpeakerTracker(library: library, myName: "Me")
    try await tracker.load()
    let (live, _) = try await streamSplit(tracker, "en-two-voices.wav")
    let voiced = live.compactMap { if case let .voice(_, s, e, n) = $0 { return (s, e, n) } else { return nil } }
    #expect(!voiced.isEmpty)
    #expect(voiced.allSatisfy { $0.2 == "Daniel" })
    // Every match lies in the slot that spoke first (Daniel's).
    let first = turns(live).first { $0.end - $0.start >= 1 }!.speaker
    var his: [SpeakerTurn] = []   // the slot's pieces joined into turns
    for t in turns(live) where t.speaker == first {
        if let l = his.last, t.start <= l.end + LiveSpeakers.joinGap {
            his[his.count - 1] = SpeakerTurn(start: l.start, end: max(l.end, t.end), speaker: first)
        } else { his.append(t) }
    }
    #expect(voiced.allSatisfy { v in his.contains { $0.start - 0.3 <= v.0 && v.1 <= $0.end + 0.3 } })
}
