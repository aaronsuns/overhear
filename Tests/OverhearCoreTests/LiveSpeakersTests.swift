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

@Test func framesBecomeTurnsWithoutWaitingForTheEnd() {
    // 4 slots, 80 ms frames, starting at frame 100 (8 s): slot 0 speaks in frames 0–2, slot 1 in 2–4.
    let p: [Float] = [
        0.9, 0, 0, 0,
        0.8, 0, 0, 0,
        0.7, 0.6, 0, 0,
        0.1, 0.9, 0, 0,
        0.2, 0.9, 0, 0,
    ]
    let t = LiveSpeakers.turns(fromFrames: p, startFrame: 100, frameCount: 5, slots: 4, frameSeconds: 0.08)
    #expect(t.count == 2)
    #expect(t[0].speaker == "0" && abs(t[0].start - 8.0) < 1e-6 && abs(t[0].end - 8.24) < 1e-6)
    #expect(t[1].speaker == "1" && abs(t[1].start - 8.16) < 1e-6 && abs(t[1].end - 8.4) < 1e-6)
}

@Test func adjacentPiecesOfATurnMerge() {
    var s = LiveSpeakers()
    for i in 0..<1000 { s.add([turn(Double(i) * 2, Double(i) * 2 + 2, "0")]) }
    #expect(s.turnCount == 1)
    s.add([turn(2000.5, 2001, "0")])   // after a pause: a new turn
    #expect(s.turnCount == 2)
}

@Test func handoverInsideOpenTurnsLabelsTheNewSpeaker() {
    // A speaks until 30 s, B from 30.4 s on; B's turn is still open, only its frames so far are known.
    var s = LiveSpeakers()
    s.add([turn(20, 30, "0")])
    s.add([turn(30.4, 32, "1")])
    s.add([turn(32, 34, "1")])
    #expect(s.label(start: 25, end: 29) == "Speaker 1")
    #expect(s.label(start: 30.4, end: 34) == "Speaker 2")
}

@Test func aVoiceMatchOnTheLineBeatsTheSlotsName() {
    // Slot 0 was named Clara, but a later stretch of it is David's voice (two people, one slot).
    var s = LiveSpeakers()
    s.add([SpeakerTurn(start: 0, end: 30, speaker: "0")])
    s.name(slot: "0", as: "Clara")
    s.voice(slot: "0", start: 12, end: 20, name: "David")
    #expect(s.label(start: 13, end: 18) == "David")
    #expect(s.label(start: 2, end: 8) == "Clara")
}

@Test func aVoiceMatchTouchingTheLineOnlyALittleDoesNotDecide() {
    var s = LiveSpeakers()
    s.add([SpeakerTurn(start: 0, end: 30, speaker: "0")])
    s.name(slot: "0", as: "Clara")
    s.voice(slot: "0", start: 12, end: 20, name: "David")
    #expect(s.label(start: 19.5, end: 26) == "Clara")   // 0.5 s of 6.5 s
}

@Test func theLaterVoiceMatchOfAStretchWins() {
    // Checks of a growing turn overlap; the newest covers the most speech.
    var s = LiveSpeakers()
    s.add([SpeakerTurn(start: 0, end: 30, speaker: "0")])
    s.voice(slot: "0", start: 0, end: 2, name: "Anna")
    s.voice(slot: "0", start: 0, end: 8, name: "Bo")
    #expect(s.label(start: 0.5, end: 1.8) == "Bo")
}

@Test func aVoiceMatchOfAnotherSlotDoesNotNameTheLine() {
    // Anna (slot 0) talks 0–10 s, matched on 2–10; Bo (slot 1) cuts in at 9. Bo's line 9.2–11.5
    // overlaps Anna's match by 35%, but slot 1 has most of it.
    var s = LiveSpeakers()
    s.add([turn(0, 10, "0"), turn(9, 12, "1")])
    s.name(slot: "0", as: "Anna")
    s.name(slot: "1", as: "Bo")
    s.voice(slot: "0", start: 2, end: 10, name: "Anna")
    #expect(s.label(start: 9.2, end: 11.5) == "Bo")
}

@Test func namingReturnsTheNumberItReplaces() {
    var s = LiveSpeakers()
    s.add([turn(0, 2, "0"), turn(3, 5, "1")])
    #expect(s.label(start: 0, end: 2) == "Speaker 1")
    // Slot 0's earlier lines said "Speaker 1": naming it tells the caller to rename them.
    #expect(s.name(slot: "0", as: "Ada") == "Speaker 1")
    #expect(s.label(start: 0, end: 2) == "Ada")
    // A slot that never labelled a line had no number to replace.
    #expect(s.name(slot: "1", as: "Bo") == nil)
    #expect(s.label(start: 3, end: 5) == "Bo")
}
