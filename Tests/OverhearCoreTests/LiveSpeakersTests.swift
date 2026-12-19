import Testing
@testable import OverhearCore

private func turn(_ start: Double, _ end: Double, _ slot: String) -> SpeakerTurn {
    SpeakerTurn(start: start, end: end, speaker: slot)
}

@Test func labelPicksMostOverlap() {
    var s = LiveSpeakers()
    s.add([turn(0, 2, "0"), turn(2, 6, "2")])
    #expect(s.label(start: 1, end: 5) == "Speaker 1")   // slot 2: 3 s against 1 s
    #expect(s.label(start: 0, end: 1.5) == "Speaker 2")
}

@Test func labelNearestWithinOneSecond() {
    var s = LiveSpeakers()
    s.add([turn(0, 2, "0"), turn(10, 12, "1")])
    #expect(s.label(start: 2.5, end: 2.9) == "Speaker 1")
    #expect(s.label(start: 9.2, end: 9.5) == "Speaker 2")
}

@Test func labelNoneFarAway() {
    var s = LiveSpeakers()
    s.add([turn(0, 2, "0")])
    #expect(s.label(start: 5, end: 6) == nil)
    var empty = LiveSpeakers()
    #expect(empty.label(start: 0, end: 1) == nil)
}

@Test func numbersFollowFirstLabel() {
    var s = LiveSpeakers()
    s.add([turn(0, 2, "3"), turn(3, 5, "1"), turn(6, 8, "3")])
    #expect(s.label(start: 3, end: 5) == "Speaker 1")   // slot 1 labels a line first
    #expect(s.label(start: 0, end: 2) == "Speaker 2")
    #expect(s.label(start: 6, end: 8) == "Speaker 2")
}

@Test func namedSlotUsesName() {
    var s = LiveSpeakers()
    s.add([turn(0, 2, "0"), turn(3, 5, "1")])
    #expect(s.label(start: 0, end: 2) == "Speaker 1")
    s.name(slot: "0", as: "Anna")
    #expect(s.label(start: 0, end: 2) == "Anna")
    // A named slot doesn't take a number, so the next unnamed one is Speaker 2 (1 was used).
    #expect(s.label(start: 3, end: 5) == "Speaker 2")
}

@Test func transcriptLabelsOthersLines() {
    var t = Transcript(myName: "Me")
    _ = t.add(Segment(track: .others, start: 1, end: 3, text: "Hello there.", isFinal: true), arrival: 4)
    _ = t.add(Segment(track: .me, start: 5, end: 6, text: "Hi.", isFinal: true), arrival: 7)
    var seen: [(Double, Double)] = []
    _ = t.flush(now: 100) { start, end in seen.append((start, end)); return "Speaker 1" }
    #expect(t.lines.map(\.speaker) == ["Speaker 1", "Me"])
    #expect(seen.count == 1 && seen[0] == (1, 3))
}

@Test func transcriptUsesArrivalWithoutEnd() {
    var t = Transcript(myName: "Me")
    _ = t.add(Segment(track: .others, start: 1, text: "Hello.", isFinal: true), arrival: 4)
    var seen: [(Double, Double)] = []
    _ = t.flush(now: 100) { start, end in seen.append((start, end)); return nil }
    #expect(t.lines.map(\.speaker) == ["Others"])
    #expect(seen.count == 1 && seen[0] == (1, 4))
}
