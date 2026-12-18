import Testing
@testable import OverhearCore

private func seg(_ track: Track, _ start: Double, _ text: String, final: Bool = true) -> Segment {
    Segment(track: track, start: start, text: text, isFinal: final)
}

@Test func renderedFormat() {
    #expect(TranscriptLine(start: 3725, speaker: "Me", text: "Hej").rendered() == "[01:02:05] Me: Hej")
}

@Test func finalSegmentsBecomeLinesInTimeOrder() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.others, 5, "second"))
    _ = t.add(seg(.me, 2, "first"))
    _ = t.flush(now: 100)
    #expect(t.lines.map(\.text) == ["first", "second"])
    #expect(t.lines.map(\.speaker) == ["Me", "Others"])
}

@Test func pendingNotInLines() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.me, 1, "hm", final: false))
    #expect(t.lines.isEmpty)
    #expect(t.pending.count == 1)
}

@Test func finalReplacesPendingOfSameTrack() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.others, 1, "hel", final: false))
    _ = t.add(seg(.others, 1, "hello", final: true))
    #expect(t.pending.isEmpty)
}

@Test func echoOfOthersDroppedFromMe() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.others, 10, "Let's ship it on Friday."))
    let out = t.add(seg(.me, 11.5, "let's ship it on friday"))
    _ = t.flush(now: 100)
    #expect(out.isEmpty)
    #expect(t.lines.count == 1)
    #expect(t.lines[0].speaker == "Others")
}

@Test func meBeforeOthersStillDeduped() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.me, 11.5, "let's ship it on friday"))
    _ = t.add(seg(.others, 10, "Let's ship it on Friday."))
    _ = t.flush(now: 100)
    #expect(t.lines.map(\.speaker) == ["Others"])
}

@Test func meHeldUntilEchoWindowPasses() {
    var t = Transcript(myName: "Me")
    let out = t.add(seg(.me, 5, "hello there"))
    #expect(out.isEmpty)
    #expect(t.flush(now: 7).isEmpty)
    #expect(t.flush(now: 8.5).map(\.text) == ["hello there"])
}

@Test func sameWordsFarApartKept() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.others, 10, "sounds good"))
    _ = t.add(seg(.me, 20, "sounds good"))
    _ = t.flush(now: 100)
    #expect(t.lines.count == 2)
}

@Test func differentTextCloseTogetherKept() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.others, 10, "we should ship on friday"))
    _ = t.add(seg(.me, 11, "yes agreed"))
    _ = t.flush(now: 100)
    #expect(t.lines.count == 2)
}

@Test func emptyTextIgnored() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.others, 1, "   "))
    _ = t.flush(now: 100)
    #expect(t.lines.isEmpty)
}

@Test func echoSimilarityThreshold() {
    let me = seg(.me, 10, "one two three four five")
    #expect(EchoDeduper.isEcho(me: me, others: [seg(.others, 9, "one two three four six")]))   // 4/6 = 0.67
    #expect(!EchoDeduper.isEcho(me: me, others: [seg(.others, 9, "one two three seven eight")])) // 3/7 = 0.43
    #expect(!EchoDeduper.isEcho(me: me, others: [seg(.others, 6.5, "one two three four five")])) // 3.5 s apart
}
