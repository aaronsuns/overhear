import Testing
@testable import OverhearCore

@Test func wordsAreComparedWithoutCaseOrPunctuation() {
    #expect(QualityScore.words("Hello, World! It's   fine.") == ["hello", "world", "it's", "fine"])
    #expect(QualityScore.words("Sign-ups are up") == ["sign", "ups", "are", "up"])
}

@Test func identicalTextHasNoErrors() {
    #expect(QualityScore.wordErrorRate(reference: "We ship on Thursday.", hypothesis: "we ship on thursday") == 0)
}

@Test func errorRateCountsSubstitutionsInsertionsAndDeletions() {
    // One substitution (four → form) in four words.
    #expect(QualityScore.wordErrorRate(reference: "the long form works", hypothesis: "the long four works") == 0.25)
    // One deletion and one insertion in four words.
    #expect(QualityScore.wordErrorRate(reference: "we ship on thursday", hypothesis: "ship on this thursday") == 0.5)
    #expect(QualityScore.wordErrorRate(reference: "", hypothesis: "") == 0)
}

@Test func labelsAreMappedToSpeakersBeforeCounting() {
    // The pass calls Anna "Speaker 2" and Ben "Speaker 1": that is right, once mapped.
    let truth = ["Anna", "Ben", "Anna", "Ben"]
    let got: [String?] = ["Speaker 2", "Speaker 1", "Speaker 2", "Speaker 1"]
    let s = QualityScore.speakerAccuracy(truth: truth, labels: got)
    #expect(s.accuracy == 1)
    #expect(s.mapping == ["Speaker 2": "Anna", "Speaker 1": "Ben"])
}

@Test func oneLabelForTwoPeopleCountsOnlyOneOfThem() {
    // Two voices merged into one label: only the person it is mapped to counts as right.
    let truth = ["Anna", "Ben", "Anna", "Chloe", "Anna"]
    let got: [String?] = ["S1", "S1", "S1", "S2", "S1"]
    let s = QualityScore.speakerAccuracy(truth: truth, labels: got)
    #expect(s.accuracy == 0.8)   // Ben's line is wrong
    #expect(s.mapping["S1"] == "Anna")
}

@Test func aMissingLabelIsWrong() {
    let s = QualityScore.speakerAccuracy(truth: ["Anna", "Ben"], labels: ["S1", nil])
    #expect(s.accuracy == 0.5)
}

@Test func eachSpeakerIsMappedFromOneLabelOnly() {
    // Anna split into two labels: only one of them maps to her.
    let s = QualityScore.speakerAccuracy(truth: ["Anna", "Anna", "Anna", "Ben"], labels: ["S1", "S1", "S3", "S2"])
    #expect(s.accuracy == 0.75)
}

@Test func eachScriptLineTakesTheLabelOfTheWordsMatchedToIt() {
    // The transcript merged Ben's two lines into one, and misheard a word.
    let script = ["Good morning everyone", "The design is done", "I fix the copy today"]
    let transcript = [(speaker: "S1", text: "Good morning everyone."),
                      (speaker: "S2", text: "The design is gone. I fix the copy today.")]
    #expect(QualityScore.lineLabels(script: script, transcript: transcript) == ["S1", "S2", "S2"])
}

@Test func aScriptLineWithNoMatchedWordsHasNoLabel() {
    let labels = QualityScore.lineLabels(script: ["hello there", "completely missing"],
                                         transcript: [(speaker: "S1", text: "hello there")])
    #expect(labels == ["S1", nil])
}
