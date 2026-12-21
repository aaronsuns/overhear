import Foundation
import Testing
@testable import OverhearCore

/// A unit vector along axis `i`, nudged toward axis `j` by `t` (distance grows with t).
private func v(_ i: Int, toward j: Int = 0, _ t: Float = 0) -> [Float] {
    var e = [Float](repeating: 0, count: 8)
    e[i] = 1
    if t > 0 { e[j] += t }
    return e
}

private func lib(_ pairs: (String, [Float])...) -> VoiceLibrary {
    var l = VoiceLibrary()
    for (i, p) in pairs.enumerated() { l.learn(name: p.0, source: "m/\(i)", embedding: p.1) }
    return l
}

@Test func distanceIsCosine() {
    #expect(VoiceLibrary.distance(v(0), v(0)) < 0.0001)
    #expect(abs(VoiceLibrary.distance(v(0), v(1)) - 1) < 0.0001)
    #expect(abs(VoiceLibrary.distance([1, 0], [2, 0])) < 0.0001)   // length does not matter
}

@Test func matchPicksClosestUnderThreshold() {
    let l = lib(("Anna", v(0)), ("Bo", v(1)))
    #expect(l.match(["S1": v(1, toward: 2, 0.2), "S2": v(0, toward: 3, 0.1)]) == ["S1": "Bo", "S2": "Anna"])
}

@Test func matchIgnoresFarVoices() {
    let l = lib(("Anna", v(0)))
    // 45 degrees apart: distance about 0.29 matches; 60+ degrees does not.
    #expect(l.match(["S1": v(0, toward: 1, 1)]) == ["S1": "Anna"])
    #expect(l.match(["S1": v(0, toward: 1, 2)]).isEmpty)
    #expect(l.match(["S1": v(5)]).isEmpty)
}

@Test func matchUsesEachNameOnce() {
    let l = lib(("Anna", v(0)))
    // Both are close to Anna; the closer one gets the name, the other stays unnamed.
    #expect(l.match(["S1": v(0, toward: 1, 0.3), "S2": v(0, toward: 1, 0.1)]) == ["S2": "Anna"])
}

@Test func matchUsesClosestSampleOfAName() {
    var l = lib(("Anna", v(0)))
    l.learn(name: "Anna", source: "m2/Speaker 1", embedding: v(4))
    #expect(l.match(["S1": v(4, toward: 6, 0.1)]) == ["S1": "Anna"])
}

@Test func learnCapsSamples() {
    var l = VoiceLibrary()
    for i in 0..<15 { l.learn(name: "Anna", source: "m\(i)/Speaker 1", embedding: v(i % 8)) }
    #expect(l.voices.count == 1)
    #expect(l.voices[0].samples.count == VoiceLibrary.maxSamples)
    #expect(l.voices[0].samples.first?.source == "m5/Speaker 1")   // the oldest went first
}

@Test func learnSameSourceMoves() {
    var l = VoiceLibrary()
    l.learn(name: "Anna", source: "m1/Speaker 2", embedding: v(0))
    l.learn(name: "Bo", source: "m2/Speaker 1", embedding: v(1))
    l.learn(name: "Bo", source: "m1/Speaker 2", embedding: v(0))   // it was Bo after all
    #expect(l.voices.map(\.name) == ["Bo"])                          // Anna had no other sample
    #expect(l.voices[0].samples.map(\.source) == ["m2/Speaker 1", "m1/Speaker 2"])
}

@Test func forgetRemoves() {
    var l = lib(("Anna", v(0)), ("Bo", v(1)))
    l.forget("Anna")
    #expect(l.voices.map(\.name) == ["Bo"])
}

@Test func loadMissingOrCorruptIsEmpty() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    #expect(VoiceLibrary.load(from: dir.appendingPathComponent("none.json")) == VoiceLibrary())
    let bad = dir.appendingPathComponent("bad.json")
    try Data("{not json".utf8).write(to: bad)
    #expect(VoiceLibrary.load(from: bad) == VoiceLibrary())   // and moved aside, see below
}

@Test func saveLoadRoundTrip() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathComponent("voices.json")
    let l = lib(("Anna", v(0)), ("Bo", v(1)))
    try l.save(to: url)   // creates the folder
    #expect(VoiceLibrary.load(from: url) == l)
}

@Test func meetingVoicesRoundTrip() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = MeetingVoices.url(for: URL(fileURLWithPath: "/x/2026-12-19-1334-standup.md"), in: folder)
    #expect(url.lastPathComponent == "2026-12-19-1334-standup.json")
    #expect(MeetingVoices.load(url).isEmpty)
    let voices = [MeetingVoice(id: "Speaker 1", label: "Speaker 1", embedding: v(0)),
                  MeetingVoice(id: "Anna", label: "Anna", embedding: v(1))]
    try MeetingVoices.save(voices, to: url)
    #expect(MeetingVoices.load(url) == voices)
}

@Test func nameValidation() {
    #expect(VoiceLibrary.isValidName("Anna Berg"))
    #expect(!VoiceLibrary.isValidName("  "))
    #expect(!VoiceLibrary.isValidName("Anna: PM"))
    #expect(!VoiceLibrary.isValidName("Anna\nBerg"))
}

@Test func unreadableLibraryIsKeptAside() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("voices.json")
    try Data("{future format".utf8).write(to: url)
    #expect(VoiceLibrary.load(from: url) == VoiceLibrary())
    let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
    #expect(files.contains { $0.hasPrefix("voices.json.unreadable") })
    #expect(!files.contains("voices.json"))
}

@Test func unlearnRemovesSource() {
    var l = VoiceLibrary()
    l.learn(name: "Anna", source: "a", embedding: v(0))
    l.learn(name: "Anna", source: "b", embedding: v(1))
    l.unlearn(source: "a")
    #expect(l.voices[0].samples.map(\.source) == ["b"])
    l.unlearn(source: "b")
    #expect(l.voices.isEmpty)
}

@Test func renameMovesTheVoiceOrJoinsAnExistingOne() {
    var lib = VoiceLibrary()
    lib.learn(name: "Anna", source: "m1/Speaker 1", embedding: [1, 0])
    lib.learn(name: "Bo", source: "m1/Speaker 2", embedding: [0, 1])
    lib.learn(name: "Bo Ek", source: "m2/Speaker 1", embedding: [0, 1])
    lib.rename("Anna", to: "Anna Berg")
    lib.rename("Bo", to: "Bo Ek")
    lib.rename("Nobody", to: "X")
    #expect(lib.voices.map(\.name).sorted() == ["Anna Berg", "Bo Ek"])
    #expect(lib.voices.first { $0.name == "Bo Ek" }?.samples.map(\.source).sorted() == ["m1/Speaker 2", "m2/Speaker 1"])
}
