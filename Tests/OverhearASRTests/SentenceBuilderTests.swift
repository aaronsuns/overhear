import Testing
@testable import OverhearASR

private func feed(_ b: inout SentenceBuilder, _ tokens: [(String, Double)]) -> [SentenceBuilder.Sentence] {
    tokens.flatMap { b.add(token: $0.0, start: $0.1, end: $0.1 + 0.1) }
}

@Test func wordPiecesSplitAcrossBatchesJoin() {
    var b = SentenceBuilder()
    #expect(feed(&b, [("▁record", 0.0)]).isEmpty)
    #expect(feed(&b, [("ing", 0.2), ("▁a", 0.4), ("▁mess", 0.6)]).isEmpty)
    #expect(b.pendingText == "recording a mess")
    let done = feed(&b, [("age", 0.8), (".", 0.9)])
    #expect(done.map(\.text) == ["recording a message."])
    #expect(done.first?.start == 0.0)
    #expect(b.pendingText == nil)
}

@Test func pauseEndsSentenceOnlyAtWordStart() {
    var b = SentenceBuilder()
    _ = feed(&b, [("▁does", 0.0), ("▁it", 0.3)])
    #expect(feed(&b, [("▁work", 2.0)]).map(\.text) == ["does it"])
    #expect(b.pendingText == "work")
}

@Test func flushReturnsRest() {
    var b = SentenceBuilder()
    _ = feed(&b, [("▁hej", 1.0), ("▁då", 1.2)])
    #expect(b.flush().map(\.text) == ["hej då"])
    #expect(b.flush().isEmpty)
}

@Test func specialTokensIgnored() {
    var b = SentenceBuilder()
    _ = feed(&b, [("<blank>", 0), ("▁hi", 0.1), ("", 0.2), ("<pad>", 0.3)])
    #expect(b.pendingText == "hi")
}
