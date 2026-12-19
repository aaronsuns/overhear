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


@Test func longSentenceArrivingLateStillComesFirst() {
    // The others spoke 0–5 s; the model finished it at 6 s. A short reply of mine started at
    // 4 s and was finished at 5 s. The file must still read others first.
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.me, 4, "yes"), arrival: 5)
    _ = t.add(seg(.others, 0, "shall we ship on friday then"), arrival: 6)
    var out: [TranscriptLine] = []
    for now in stride(from: 5.0, through: 20, by: 0.5) { out += t.flush(now: now) }
    #expect(out.map(\.text) == ["shall we ship on friday then", "yes"])
}

@Test func echoArrivingBeforeLongOriginalIsDropped() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.me, 1, "we should ship on friday"), arrival: 6)
    _ = t.flush(now: 7)
    _ = t.add(seg(.others, 0.5, "We should ship on Friday."), arrival: 8)
    var out: [TranscriptLine] = []
    for now in stride(from: 8.0, through: 30, by: 0.5) { out += t.flush(now: now) }
    #expect(out.map(\.speaker) == ["Others"])
}

@Test func punctuationOnlyLinesAreDropped() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.me, 1, "."))
    _ = t.add(seg(.others, 2, " , "))
    #expect(t.flush(now: 100).isEmpty)
}

@Test func leadingPunctuationIsTrimmed() {
    var t = Transcript(myName: "Me")
    _ = t.add(seg(.me, 1, ", hello testing, testing."))
    #expect(t.flush(now: 100).map(\.text) == ["hello testing, testing."])
}
