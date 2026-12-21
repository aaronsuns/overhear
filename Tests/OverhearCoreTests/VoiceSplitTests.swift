import Foundation
import Testing
@testable import OverhearCore

/// A unit vector along `axis` (of 8), nudged slightly towards `noise` so turns aren't identical.
private func v(_ axis: Int, noise: Int = 7, by amount: Float = 0.1) -> [Float] {
    var x = [Float](repeating: 0, count: 8)
    x[axis] = 1
    x[noise] += amount
    return x
}

private func t(_ start: TimeInterval, _ end: TimeInterval, _ id: String, _ e: [Float]?) -> VoicedTurn {
    VoicedTurn(start: start, end: end, speaker: id, embedding: e)
}

@Test func splitsTwoDistantVoicesInOneLabel() {
    // S1 holds voice A (36 s) and voice B (24 s); S2 is someone else.
    var turns: [VoicedTurn] = []
    for i in 0..<6 { turns.append(t(Double(i) * 20, Double(i) * 20 + 6, "S1", v(0, by: Float(i) * 0.02))) }
    for i in 0..<4 { turns.append(t(Double(i) * 20 + 10, Double(i) * 20 + 16, "S1", v(1, by: Float(i) * 0.02))) }
    turns.append(t(200, 230, "S2", v(2)))
    let r = VoiceSplit.split(turns, voices: ["S1": v(0), "S2": v(2)])
    let a = Set(r.turns.filter { $0.start.truncatingRemainder(dividingBy: 20) == 0 && $0.start < 200 }.map(\.speaker))
    let b = Set(r.turns.filter { $0.start.truncatingRemainder(dividingBy: 20) == 10 }.map(\.speaker))
    #expect(a == ["S1"])          // the larger half keeps the id
    #expect(b.count == 1)
    #expect(b != ["S1"] && b != ["S2"])
    #expect(r.voices.count == 3)
    let newID = b.first!
    #expect(VoiceLibrary.distance(r.voices[newID]!, v(1)) < 0.05)
    #expect(VoiceLibrary.distance(r.voices["S1"]!, v(0)) < 0.05)
    #expect(r.voices["S2"] == v(2))   // untouched voice keeps the diarizer's embedding
}

@Test func oneVoiceWithSmallDifferencesIsNotSplit() {
    var turns: [VoicedTurn] = []
    for i in 0..<10 { turns.append(t(Double(i) * 10, Double(i) * 10 + 6, "S1", v(0, noise: i % 2 == 0 ? 6 : 7, by: 0.3))) }
    let r = VoiceSplit.split(turns, voices: ["S1": v(0)])
    #expect(Set(r.turns.map(\.speaker)) == ["S1"])
    #expect(r.voices == ["S1": v(0)])
}

@Test func aSmallSecondVoiceIsNotSplitOff() {
    // B has only 12 s: too little to be sure it is a person.
    var turns: [VoicedTurn] = []
    for i in 0..<8 { turns.append(t(Double(i) * 10, Double(i) * 10 + 6, "S1", v(0))) }
    turns.append(t(100, 106, "S1", v(1)))
    turns.append(t(110, 116, "S1", v(1)))
    let r = VoiceSplit.split(turns, voices: ["S1": v(0)])
    #expect(Set(r.turns.map(\.speaker)) == ["S1"])
}

@Test func shortTurnsGoToTheNearerHalfOrStayWithTheLarger() {
    var turns: [VoicedTurn] = []
    for i in 0..<5 { turns.append(t(Double(i) * 10, Double(i) * 10 + 6, "S1", v(0))) }
    for i in 0..<4 { turns.append(t(Double(i) * 10 + 100, Double(i) * 10 + 106, "S1", v(1))) }
    turns.append(t(200, 201.2, "S1", v(1)))   // 1.2 s with an embedding: nearer half
    turns.append(t(210, 210.5, "S1", nil))    // too short to embed: larger half
    let r = VoiceSplit.split(turns, voices: ["S1": v(0)])
    let other = r.turns.first { $0.start == 100 }!.speaker
    #expect(other != "S1")
    #expect(r.turns.first { $0.start == 200 }!.speaker == other)
    #expect(r.turns.first { $0.start == 210 }!.speaker == "S1")
}

@Test func threeVoicesInOneLabelAllComeApart() {
    var turns: [VoicedTurn] = []
    for axis in 0..<3 {
        for i in 0..<4 { turns.append(t(Double(axis * 100 + i * 10), Double(axis * 100 + i * 10 + 7), "S1", v(axis))) }
    }
    let r = VoiceSplit.split(turns, voices: ["S1": v(0)])
    #expect(Set(r.turns.map(\.speaker)).count == 3)
    #expect(r.voices.count == 3)
}

@Test func newIDsDoNotCollideWithExistingOnes() {
    var turns: [VoicedTurn] = []
    for i in 0..<4 { turns.append(t(Double(i) * 10, Double(i) * 10 + 7, "S1", v(0))) }
    for i in 0..<4 { turns.append(t(Double(i) * 10 + 100, Double(i) * 10 + 107, "S1", v(1))) }
    turns.append(t(300, 330, "S1b", v(2)))
    let r = VoiceSplit.split(turns, voices: ["S1": v(0), "S1b": v(2)])
    let ids = Set(r.turns.map(\.speaker))
    #expect(ids.count == 3)
    #expect(r.turns.first { $0.start == 300 }!.speaker == "S1b")
}

@Test func nearestVoiceWithinLimit() {
    let voices = ["S1": v(0), "S2": v(1)]
    #expect(VoiceSplit.nearest(v(1, by: 0.2), in: voices) == "S2")
    #expect(VoiceSplit.nearest(v(3), in: voices) == nil)   // far from both
}

@Test func aTurnThatClearlySoundsLikeSomeoneElseMovesToThem() {
    // S1 and S2 are two clear voices; one 3 s turn labelled S1 has S2's voice.
    var turns: [VoicedTurn] = []
    for i in 0..<6 { turns.append(t(Double(i) * 10, Double(i) * 10 + 6, "S1", v(0))) }
    for i in 0..<6 { turns.append(t(Double(i) * 10 + 100, Double(i) * 10 + 106, "S2", v(1))) }
    turns.append(t(200, 203, "S1", v(1, by: 0.2)))     // S2's voice, labelled S1
    turns.append(t(210, 211.2, "S1", v(1)))            // too short to judge: stays
    turns.append(t(220, 223, "S1", v(3)))              // near nobody: stays
    let r = VoiceSplit.split(turns, voices: ["S1": v(0), "S2": v(1)])
    #expect(r.turns.first { $0.start == 200 }?.speaker == "S2")
    #expect(r.turns.first { $0.start == 210 }?.speaker == "S1")
    #expect(r.turns.first { $0.start == 220 }?.speaker == "S1")
}
