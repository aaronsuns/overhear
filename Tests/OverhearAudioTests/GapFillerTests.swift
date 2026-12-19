import Testing
@testable import OverhearAudio

@Test func steadyAudioNeedsNoPadding() {
    var g = GapFiller(rate: 16_000)
    var padded = 0
    for i in 1...100 { padded += g.silenceBefore(frames: 1_600, at: Double(i) * 0.1) }
    #expect(padded == 0)
}

@Test func outageIsPaddedWithSilence() {
    var g = GapFiller(rate: 16_000)
    #expect(g.silenceBefore(frames: 16_000, at: 1.0) == 0)
    // Ten seconds with nothing, then audio again.
    let pad = g.silenceBefore(frames: 1_600, at: 11.1)
    #expect(abs(pad - 160_000) <= 1_600)
    #expect(g.silenceBefore(frames: 1_600, at: 11.2) == 0)
}

@Test func lateStartIsPadded() {
    var g = GapFiller(rate: 16_000)
    // The first buffer came 2 s after recording started (a permission dialog).
    #expect(abs(g.silenceBefore(frames: 1_600, at: 2.1) - 32_000) <= 1_600)
}
