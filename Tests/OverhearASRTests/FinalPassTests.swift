import Foundation
import Testing
@testable import OverhearASR
@testable import OverhearCore

// Runs the real models (Parakeet and the speaker diarizer); downloads them the first time.
private let modelTests = ProcessInfo.processInfo.environment["OVERHEAR_MODEL_TESTS"] == "1"

private func fixture(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
}

@Test(.enabled(if: modelTests)) func twoVoicesGiveTwoSpeakers() async throws {
    let pass = FinalPass()
    try await pass.load()
    let r = try await pass.run(me: nil, others: fixture("en-two-voices.wav"), myName: "Me")
    for l in r.lines { print(l.rendered()) }
    #expect(r.lines.count >= 2)
    #expect(Set(r.lines.map(\.speaker)).count == 2)
    #expect(r.speakers == ["Speaker 1", "Speaker 2"])
    #expect(r.lines.map(\.text).joined(separator: " ").lowercased().contains("release"))
}

@Test(.enabled(if: modelTests)) func meOnly() async throws {
    let pass = FinalPass()
    try await pass.load()
    let r = try await pass.run(me: fixture("en-two-sentences.wav"), others: nil, myName: "Me")
    #expect(r.speakers == ["Me"])
    #expect(r.lines.map(\.text).joined(separator: " ").lowercased().contains("friday"))
}

@Test(.enabled(if: modelTests)) func namedVoiceRecognised() async throws {
    let pass = FinalPass()
    try await pass.load()
    // Daniel alone, named once; the two-voice meeting then calls him by name.
    let daniel = try await pass.diarize(fixture("en-long.wav")).voices
    #expect(daniel.count == 1)
    var library = VoiceLibrary()
    library.learn(name: "Daniel", source: "en-long/Speaker 1", embedding: daniel.values.first!)
    let r = try await pass.run(me: nil, others: fixture("en-two-voices.wav"), myName: "Me", library: library)
    for l in r.lines { print(l.rendered()) }
    #expect(r.speakers == ["Daniel", "Speaker 1"])
    #expect(r.lines.first?.speaker == "Daniel")
    #expect(Set(r.voices.keys) == ["Daniel", "Speaker 1"])
    #expect(VoiceLibrary.distance(r.voices["Daniel"]!, daniel.values.first!) < VoiceLibrary.matchDistance)
}
