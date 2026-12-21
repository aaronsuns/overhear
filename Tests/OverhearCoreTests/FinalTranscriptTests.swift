import Foundation
import Testing
@testable import OverhearCore

private func w(_ start: TimeInterval, _ text: String, _ dur: TimeInterval = 0.3) -> TimedWord {
    TimedWord(start: start, end: start + dur, text: text)
}

private func turn(_ start: TimeInterval, _ end: TimeInterval, _ id: String) -> SpeakerTurn {
    SpeakerTurn(start: start, end: end, speaker: id)
}

@Test func wordsJoinPieces() {
    let words = FinalTranscript.words(fromTokens: [
        ("▁re", 1.0, 1.1), ("cord", 1.1, 1.2), ("ing", 1.2, 1.3), ("▁now", 1.4, 1.6), (".", 1.6, 1.7),
    ])
    #expect(words == [TimedWord(start: 1.0, end: 1.3, text: "recording"), TimedWord(start: 1.4, end: 1.7, text: "now.")])
}

@Test func wordsFirstTokenWithoutBoundaryStartsWord() {
    let words = FinalTranscript.words(fromTokens: [("Hi", 0, 0.2), ("▁there", 0.3, 0.5)])
    #expect(words.map(\.text) == ["Hi", "there"])
}

@Test func othersSplitBySpeaker() {
    let r = FinalTranscript.build(
        me: [], others: [w(1, "Hello"), w(1.5, "all"), w(3, "Hi"), w(3.5, "Anna")],
        turns: [turn(0.9, 2, "A"), turn(2.9, 4, "B")], myName: "Aaron")
    #expect(r.lines == [
        TranscriptLine(start: 1, speaker: "Speaker 1", text: "Hello all"),
        TranscriptLine(start: 3, speaker: "Speaker 2", text: "Hi Anna"),
    ])
    #expect(r.speakers == ["Speaker 1", "Speaker 2"])
}

@Test func speakersNumberedByFirstAppearance() {
    let r = FinalTranscript.build(
        me: [], others: [w(1, "one"), w(3, "two"), w(5, "three")],
        turns: [turn(0, 2, "S3"), turn(2.5, 4, "S0"), turn(4.5, 6, "S3")], myName: "Me")
    #expect(r.lines.map(\.speaker) == ["Speaker 1", "Speaker 2", "Speaker 1"])
}

@Test func sentencePauseBreaksLine() {
    let r = FinalTranscript.build(
        me: [w(1, "Done."), w(3, "Next"), w(3.4, "one."), w(3.9, "Go")], others: [], turns: [], myName: "Me")
    // 1.3 → 3.0 is a pause after a full stop; 3.7 → 3.9 is too short a pause.
    #expect(r.lines.map(\.text) == ["Done.", "Next one. Go"])
    #expect(r.lines.map(\.start) == [1, 3])
}

@Test func pauseWithoutSentenceEndKeepsLine() {
    let r = FinalTranscript.build(me: [w(1, "and"), w(4, "then")], others: [], turns: [], myName: "Me")
    #expect(r.lines.map(\.text) == ["and then"])
}

@Test func longLineCapped30s() {
    let words = (0..<40).map { w(Double($0), "word") }
    let r = FinalTranscript.build(me: words, others: [], turns: [], myName: "Me")
    #expect(r.lines.count == 2)
    #expect(r.lines[1].start == 30)
}

@Test func wordWithoutTurnFollowsPrevious() {
    let r = FinalTranscript.build(
        me: [], others: [w(1, "one"), w(2, "two"), w(10, "far")],
        turns: [turn(0, 1.5, "A"), turn(1.8, 2.5, "B")], myName: "Me")
    #expect(r.lines.map(\.speaker) == ["Speaker 1", "Speaker 2"])
    #expect(r.lines.last?.text == "two far")
}

@Test func wordNearATurnTakesIt() {
    let r = FinalTranscript.build(
        me: [], others: [w(1, "one"), w(5, "two")],
        turns: [turn(0, 2, "A"), turn(5.5, 7, "B")], myName: "Me")
    #expect(r.lines.map(\.speaker) == ["Speaker 1", "Speaker 2"])
}

@Test func noTurnsMeansSpeaker1() {
    let r = FinalTranscript.build(me: [], others: [w(1, "hello")], turns: [], myName: "Me")
    #expect(r.lines == [TranscriptLine(start: 1, speaker: "Speaker 1", text: "hello")])
}

@Test func echoOfOthersDropped() {
    let others = [w(1, "the"), w(1.2, "release"), w(1.4, "is"), w(1.6, "on"), w(1.8, "Friday.")]
    let me = [w(1.3, "the"), w(1.5, "release"), w(1.7, "is"), w(1.9, "on"), w(2.1, "Friday."),
              w(8, "Sounds"), w(8.3, "good.")]
    let r = FinalTranscript.build(me: me, others: others, turns: [turn(0, 3, "A")], myName: "Aaron")
    #expect(r.lines.map(\.speaker) == ["Speaker 1", "Aaron"])
    #expect(r.lines.last?.text == "Sounds good.")
}

@Test func mergedInTimeOrder() {
    let r = FinalTranscript.build(
        me: [w(2, "mine")], others: [w(1, "first"), w(3, "third")],
        turns: [turn(0, 1.5, "A"), turn(2.5, 4, "B")], myName: "Aaron")
    #expect(r.lines.map(\.text) == ["first", "mine", "third"])
    #expect(r.speakers == ["Aaron", "Speaker 1", "Speaker 2"])
}

@Test func emptyInputsGiveNoLines() {
    let r = FinalTranscript.build(me: [], others: [], turns: [turn(0, 1, "A")], myName: "Me")
    #expect(r.lines.isEmpty)
    #expect(r.speakers.isEmpty)
}

@Test func wordsSpaceMarksBoundaryToo() {
    // FluidAudio's token timings carry " " where the model's vocabulary has "▁".
    let words = FinalTranscript.words(fromTokens: [(" The", 0, 0.2), (" rel", 0.3, 0.4), ("ease", 0.4, 0.5)])
    #expect(words.map(\.text) == ["The", "release"])
}

@Test func echoInsideLongerLineDropped() {
    let mine = ["hi", "there", "I", "am", "here"].enumerated().map { w(Double($0.offset) * 0.4, $0.element) }
    let echoed = ["To", "test", "your", "call", "quality,", "record"]
    let others = echoed.enumerated().map { w(5 + Double($0.offset) * 0.4, $0.element) }
    let heard = echoed.enumerated().map { w(5.2 + Double($0.offset) * 0.4, $0.element.lowercased()) }
    let r = FinalTranscript.build(me: mine + heard + [w(8.5, "okay")], others: others,
                                  turns: [turn(4.9, 8, "A")], myName: "Aaron")
    #expect(r.lines.filter { $0.speaker == "Aaron" }.map(\.text) == ["hi there I am here", "okay"])
}

@Test func sharedSingleWordKept() {
    let r = FinalTranscript.build(
        me: [w(1, "yes"), w(1.3, "the"), w(1.6, "plan")], others: [w(1.2, "the")],
        turns: [turn(1, 1.5, "A")], myName: "Aaron")
    #expect(r.lines.first { $0.speaker == "Aaron" }?.text == "yes the plan")
}

@Test func standaloneSpaceTokenStartsNextWord() {
    // Parakeet spells " 2023" as " ", "2", "0", "2", "3".
    let tokens: [(token: String, start: TimeInterval, end: TimeInterval)] =
        [(" in", 0, 0.1), (" ", 0.1, 0.1), ("2", 0.1, 0.2), ("0", 0.2, 0.3), ("2", 0.3, 0.4), ("3", 0.4, 0.5),
         (" paid", 0.6, 0.7), ("▁", 0.7, 0.7), ("5", 0.7, 0.8), ("0", 0.8, 0.9)]
    #expect(FinalTranscript.words(fromTokens: tokens).map(\.text) == ["in", "2023", "paid", "50"])
}

@Test func echoMatchingIsFastOnLongMeetings() {
    // Four hours, a word every half second on each side: must not compare every pair.
    let n = 28_800
    let me = (0..<n).map { w(Double($0) / 2, "m\($0 % 50)") }
    let others = (0..<n).map { w(Double($0) / 2 + 0.25, "o\($0 % 50)") }
    let t0 = Date()
    _ = FinalTranscript.build(me: me, others: others, turns: [], myName: "Me")
    #expect(Date().timeIntervalSince(t0) < 5)
}

@Test func knownVoiceLabelledByName() {
    let r = FinalTranscript.build(
        me: [], others: [w(1, "Hello"), w(3, "Hi")],
        turns: [turn(0.9, 2, "A"), turn(2.9, 4, "B")], myName: "Aaron", known: ["B": "Anna"])
    #expect(r.lines.map(\.speaker) == ["Speaker 1", "Anna"])
    #expect(r.speakers == ["Speaker 1", "Anna"])
}

@Test func unknownNumberedAmongUnknownOnly() {
    let r = FinalTranscript.build(
        me: [], others: [w(1, "one"), w(3, "two"), w(5, "three")],
        turns: [turn(0, 2, "A"), turn(2.5, 4, "B"), turn(4.5, 6, "C")], myName: "Me", known: ["A": "Anna"])
    #expect(r.lines.map(\.speaker) == ["Anna", "Speaker 1", "Speaker 2"])
}

@Test func voiceIDsMapLabels() {
    let r = FinalTranscript.build(
        me: [w(0.2, "Hey")], others: [w(1, "one"), w(3, "two")],
        turns: [turn(0, 2, "A"), turn(2.5, 4, "B")], myName: "Me", known: ["B": "Bo"])
    #expect(r.voiceIDs == ["Speaker 1": "A", "Bo": "B"])
}

@Test func knownNameEqualToMineIsIgnored() {
    let r = FinalTranscript.build(
        me: [w(0.2, "Hey")], others: [w(1, "one")], turns: [turn(0, 2, "A")], myName: "Aaron", known: ["A": "Aaron"])
    #expect(r.lines.map(\.speaker) == ["Aaron", "Speaker 1"])
}

@Test func uncoveredStretchesAreWordsWithoutATurn() {
    let words = [
        w(1, "Covered"),                                  // inside A
        w(10, "How"), w(10.4, "are"), w(10.8, "you"), w(11.2, "doing", 0.5),   // 10–11.7: 1.7 s, no turn
        w(20, "Hi"),                                      // alone, 0.3 s: too short
        w(30, "One"), w(31.0, "two"),                     // 0.7 s gap: two stretches, each too short
    ]
    let s = FinalTranscript.uncoveredStretches(words, turns: [turn(0.5, 2, "A")])
    #expect(s.count == 1)
    #expect(abs(s[0].lowerBound - 10) < 0.001 && abs(s[0].upperBound - 11.7) < 0.001)
}

@Test func uncoveredStretchStartsAfterTheLastCoveredWord() {
    // "end" overlaps the turn, so it belongs to it; the words after it form the stretch.
    let words = [w(1.9, "end", 0.3), w(2.3, "of"), w(2.7, "the"), w(3.1, "long"), w(3.5, "sentence", 0.5)]
    let s = FinalTranscript.uncoveredStretches(words, turns: [turn(0.5, 2, "A")])
    #expect(s.count == 1)
    #expect(abs(s[0].lowerBound - 2.3) < 0.001 && abs(s[0].upperBound - 4.0) < 0.001)
}

@Test func speakerChangeMovesBackToThePauseBeforeIt() {
    // B's turn starts late: "Great," is B's, after A's sentence and a pause.
    let r = FinalTranscript.build(
        me: [], others: [w(1, "the"), w(1.4, "PRs."), w(2.6, "Great,"), w(3.0, "great."), w(3.4, "I"), w(3.8, "merged")],
        turns: [turn(0.9, 2.9, "A"), turn(2.95, 4.2, "B")], myName: "Aaron")
    #expect(r.lines.map(\.text) == ["the PRs.", "Great, great. I merged"])
}

@Test func speakerChangeMovesForwardToTheSentenceEnd() {
    // A's last word "it?" spills into B's turn; the pause after it is the real change.
    let r = FinalTranscript.build(
        me: [], others: [w(1, "how"), w(1.4, "do"), w(1.8, "you"), w(2.2, "do"), w(2.55, "it?"), w(3.4, "I"), w(3.8, "use")],
        turns: [turn(0.9, 2.5, "A"), turn(2.5, 4.2, "B")], myName: "Aaron")
    #expect(r.lines.map(\.text) == ["how do you do it?", "I use"])
}

@Test func speakerChangeWithoutABetterBreakStays() {
    // Even gaps, no sentence end nearby: the diarizer's change stands.
    let r = FinalTranscript.build(
        me: [], others: [w(1, "a"), w(1.4, "b"), w(1.8, "c"), w(2.2, "d"), w(2.6, "e"), w(3.0, "f")],
        turns: [turn(0.9, 2.0, "A"), turn(2.0, 3.4, "B")], myName: "Aaron")
    #expect(r.lines.map(\.text) == ["a b c", "d e f"])
}

@Test func aShortReplyAtAChangeStaysWithItsSpeaker() {
    // B answers "Yes.", pauses, goes on: the turns are right and nothing should move.
    let r = FinalTranscript.build(
        me: [], others: [w(1, "Can"), w(1.4, "you"), w(1.8, "do"), w(2.2, "it?"), w(2.9, "Yes."), w(4.0, "I"), w(4.4, "will"), w(4.8, "start")],
        turns: [turn(0.9, 2.6, "A"), turn(2.8, 5.6, "B")], myName: "Aaron")
    #expect(r.lines.map(\.text) == ["Can you do it?", "Yes. I will start"])
}

@Test func aClosingWordStaysWithItsSpeaker() {
    // A: "That's the plan." [pause] "Thanks." then B speaks: "Thanks." is A's.
    let r = FinalTranscript.build(
        me: [], others: [w(1, "That's"), w(1.4, "the"), w(1.8, "plan."), w(4.1, "Thanks."), w(4.6, "Sure,"), w(5.0, "I"), w(5.4, "will")],
        turns: [turn(0.9, 4.45, "A"), turn(4.5, 6.0, "B")], myName: "Aaron")
    #expect(r.lines.map(\.text) == ["That's the plan.", "Thanks.", "Sure, I will"])
}

@Test func uncoveredStretchesStayInsideTheAudio() {
    // The speech model timed the last words past the end of the audio (20 s).
    let words = [w(17, "one"), w(17.5, "two"), w(18, "three"), w(18.5, "four"), w(19.1, "five", 1.3),
                 w(30, "beyond"), w(30.4, "the"), w(30.8, "end"), w(31.2, "entirely")]
    let s = FinalTranscript.uncoveredStretches(words, turns: [], audioEnd: 20)
    #expect(s.count == 1)
    #expect(abs(s[0].lowerBound - 17) < 0.001 && abs(s[0].upperBound - 20) < 0.001)
}
