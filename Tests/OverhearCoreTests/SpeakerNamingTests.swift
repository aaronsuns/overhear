import Foundation
import Testing
@testable import OverhearCore

private struct Folders {
    let out: URL
    let voices: URL
    init() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("overhear-sn-\(UUID().uuidString)")
        out = root.appendingPathComponent("meetings")
        voices = root.appendingPathComponent("voices")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    }

    /// A final transcript with `body` and its saved voices (`(id, label, axis)`).
    @discardableResult
    func meeting(_ stem: String, speakers: [String], body: String, voices: [(String, String, Int)]) throws -> URL {
        let md = out.appendingPathComponent("\(stem).md")
        try ("---\ntitle: \"Sync\"\nspeakers: \(MeetingFile.yamlList(speakers))\nstatus: final\n---\n" + body)
            .write(to: md, atomically: true, encoding: .utf8)
        if !voices.isEmpty {
            try MeetingVoices.save(voices.map { MeetingVoice(id: $0.0, label: $0.1, embedding: axis($0.2)) },
                                   to: MeetingVoices.url(for: md, in: self.voices))
        }
        return md
    }
}

private func axis(_ i: Int) -> [Float] {
    var e = [Float](repeating: 0, count: 4)
    e[i] = 1
    return e
}

private let body = "\n[00:00:01] Aaron: Hi all.\n\n[00:00:03] Speaker 1: Hello.\n\n[00:00:05] Speaker 2: Morning.\n"

@Test func meetingsListsNameableNewestFirst() throws {
    let f = Folders()
    try f.meeting("2026-12-18-0900-a", speakers: ["Speaker 1"], body: body, voices: [("Speaker 1", "Speaker 1", 0)])
    try f.meeting("2026-12-19-0900-b", speakers: ["Speaker 1"], body: body, voices: [("Speaker 1", "Speaker 1", 0)])
    try f.meeting("2026-12-19-1000-c", speakers: ["Aaron"], body: body, voices: [])   // no voices
    let gone = try f.meeting("2026-12-19-1100-d", speakers: ["Speaker 1"], body: body, voices: [("Speaker 1", "Speaker 1", 0)])
    try FileManager.default.removeItem(at: gone)                                        // transcript deleted
    let names = SpeakerNaming.meetings(outputFolder: f.out, voicesFolder: f.voices).map(\.lastPathComponent)
    #expect(names == ["2026-12-19-0900-b.md", "2026-12-18-0900-a.md"])
}

@Test func applyRenamesFileLearnsAndUpdatesVoices() throws {
    let f = Folders()
    let md = try f.meeting("2026-12-19-0900-b", speakers: ["Aaron", "Speaker 1", "Speaker 2"], body: body,
                           voices: [("Speaker 1", "Speaker 1", 0), ("Speaker 2", "Speaker 2", 1)])
    var library = VoiceLibrary()
    try SpeakerNaming.apply(transcript: md, names: ["Speaker 1": " Anna ", "Speaker 2": "Speaker 2"],
                            library: &library, voicesFolder: f.voices)
    let text = try String(contentsOf: md, encoding: .utf8)
    #expect(text.contains("[00:00:03] Anna: Hello.\n"))
    #expect(text.contains("[00:00:05] Speaker 2: Morning.\n"))
    #expect(text.contains("speakers: [\"Aaron\", \"Anna\", \"Speaker 2\"]\n"))
    // Only a real name is learned, from this meeting's voice.
    #expect(library.voices.map(\.name) == ["Anna"])
    #expect(library.voices[0].samples == [.init(source: "2026-12-19-0900-b/Speaker 1", embedding: axis(0))])
    #expect(MeetingVoices.load(MeetingVoices.url(for: md, in: f.voices)).map(\.label) == ["Anna", "Speaker 2"])
}

@Test func applyTwiceMovesTheSample() throws {
    let f = Folders()
    let md = try f.meeting("2026-12-19-0900-b", speakers: ["Speaker 1"], body: body, voices: [("Speaker 1", "Speaker 1", 0)])
    var library = VoiceLibrary()
    try SpeakerNaming.apply(transcript: md, names: ["Speaker 1": "Anna"], library: &library, voicesFolder: f.voices)
    try SpeakerNaming.apply(transcript: md, names: ["Anna": "Anne"], library: &library, voicesFolder: f.voices)
    #expect(library.voices.map(\.name) == ["Anne"])
    #expect(try String(contentsOf: md, encoding: .utf8).contains("[00:00:03] Anne: Hello.\n"))
}

@Test func applyMergesTwoVoicesUnderOneName() throws {
    let f = Folders()
    let md = try f.meeting("2026-12-19-0900-b", speakers: ["Speaker 1", "Speaker 2"], body: body,
                           voices: [("Speaker 1", "Speaker 1", 0), ("Speaker 2", "Speaker 2", 1)])
    var library = VoiceLibrary()
    try SpeakerNaming.apply(transcript: md, names: ["Speaker 1": "Anna", "Speaker 2": "Anna"],
                            library: &library, voicesFolder: f.voices)
    #expect(library.voices.count == 1)
    #expect(library.voices[0].samples.count == 2)
    #expect(SpeakerNaming.labels(transcript: md, voicesFolder: f.voices) == ["Anna"])
    #expect(try String(contentsOf: md, encoding: .utf8).contains("speakers: [\"Anna\"]\n"))
}

@Test func applyRejectsInvalidName() throws {
    let f = Folders()
    let md = try f.meeting("2026-12-19-0900-b", speakers: ["Speaker 1"], body: body, voices: [("Speaker 1", "Speaker 1", 0)])
    var library = VoiceLibrary()
    #expect(throws: SpeakerNaming.InvalidName.self) {
        try SpeakerNaming.apply(transcript: md, names: ["Speaker 1": "Anna: PM"], library: &library, voicesFolder: f.voices)
    }
    #expect(library.voices.isEmpty)
    #expect(try String(contentsOf: md, encoding: .utf8).contains("[00:00:03] Speaker 1: Hello.\n"))
}

@Test func emptyNameKeepsLabel() throws {
    let f = Folders()
    let md = try f.meeting("2026-12-19-0900-b", speakers: ["Speaker 1"], body: body, voices: [("Speaker 1", "Speaker 1", 0)])
    var library = VoiceLibrary()
    try SpeakerNaming.apply(transcript: md, names: ["Speaker 1": "  "], library: &library, voicesFolder: f.voices)
    #expect(library.voices.isEmpty)
    #expect(try String(contentsOf: md, encoding: .utf8).contains("[00:00:03] Speaker 1: Hello.\n"))
}

@Test func placeholderLabels() {
    #expect(SpeakerNaming.isPlaceholder("Speaker 1"))
    #expect(SpeakerNaming.isPlaceholder("Speaker 12"))
    #expect(!SpeakerNaming.isPlaceholder("Speaker"))
    #expect(!SpeakerNaming.isPlaceholder("Anna"))
}

@Test func samplesPreferLongerLines() {
    let lines = [
        TranscriptLine(start: 1, speaker: "Speaker 1", text: "Yes."),
        TranscriptLine(start: 2, speaker: "Aaron", text: "So what do we do about the budget then?"),
        TranscriptLine(start: 3, speaker: "Speaker 1", text: "I think we should move the launch by a week."),
        TranscriptLine(start: 4, speaker: "Speaker 1", text: "Okay."),
        TranscriptLine(start: 5, speaker: "Speaker 1", text: "Marketing needs two weeks of notice before that."),
        TranscriptLine(start: 6, speaker: "Speaker 1", text: "And one more long line that is not needed here."),
    ]
    #expect(SpeakerNaming.samples(for: "Speaker 1", in: lines).map(\.start) == [3, 5])
    #expect(SpeakerNaming.samples(for: "Nobody", in: lines).isEmpty)
    #expect(SpeakerNaming.samples(for: "Speaker 1", in: Array(lines.prefix(1))).map(\.start) == [1])
}

@Test func renamingBackToPlaceholderUnlearns() throws {
    let f = Folders()
    let md = try f.meeting("2026-12-19-0900-b", speakers: ["Speaker 1"], body: body, voices: [("Speaker 1", "Speaker 1", 0)])
    var library = VoiceLibrary()
    library.learn(name: "Anna", source: "other/Speaker 1", embedding: axis(1))
    try SpeakerNaming.apply(transcript: md, names: ["Speaker 1": "Anna"], library: &library, voicesFolder: f.voices)
    #expect(library.voices[0].samples.count == 2)
    try SpeakerNaming.apply(transcript: md, names: ["Anna": "Speaker 1"], library: &library, voicesFolder: f.voices)
    #expect(library.voices[0].samples.map(\.source) == ["other/Speaker 1"])
    #expect(try String(contentsOf: md, encoding: .utf8).contains("[00:00:03] Speaker 1: Hello.\n"))
}

@Test func unchangedNamesAreNotLearnedAgain() throws {
    let f = Folders()
    // The pass recognised Anna; the user forgot her, then named Speaker 2 in the same meeting.
    let md = try f.meeting("2026-12-19-0900-b", speakers: ["Anna", "Speaker 2"],
                           body: "\n[00:00:03] Anna: Hello.\n\n[00:00:05] Speaker 2: Morning.\n",
                           voices: [("Anna", "Anna", 0), ("Speaker 2", "Speaker 2", 1)])
    var library = VoiceLibrary()
    try SpeakerNaming.apply(transcript: md, names: ["Anna": "Anna", "Speaker 2": "Bo"], library: &library, voicesFolder: f.voices)
    #expect(library.voices.map(\.name) == ["Bo"])
}

@Test func myNameIsRejected() throws {
    let f = Folders()
    let md = try f.meeting("2026-12-19-0900-b", speakers: ["Speaker 1"], body: body, voices: [("Speaker 1", "Speaker 1", 0)])
    var library = VoiceLibrary()
    #expect(throws: SpeakerNaming.InvalidName.self) {
        try SpeakerNaming.apply(transcript: md, names: ["Speaker 1": "Aaron"], myName: "Aaron",
                                library: &library, voicesFolder: f.voices)
    }
    #expect(library.voices.isEmpty)
}

@Test func sweepKeepsVoicesOfMissingTranscriptsUntilOld() throws {
    let f = Folders()
    let recent = try f.meeting("2026-12-19-0900-b", speakers: ["Speaker 1"], body: body, voices: [("Speaker 1", "Speaker 1", 0)])
    let old = try f.meeting("2026-10-01-0900-a", speakers: ["Speaker 1"], body: body, voices: [("Speaker 1", "Speaker 1", 0)])
    // An unmounted or evicted transcripts folder must not cost the voices.
    try FileManager.default.removeItem(at: recent)
    let now = ISO8601DateFormatter().date(from: "2026-12-20T12:00:00Z")!
    SpeakerNaming.sweep(outputFolder: f.out, voicesFolder: f.voices, keepDays: 30, now: now)
    let left = try FileManager.default.contentsOfDirectory(atPath: f.voices.path)
    #expect(left == [MeetingVoices.url(for: recent, in: f.voices).lastPathComponent])
    _ = old
}

@Test func suggestionsPutAttendeesFirstThenLibraryNames() {
    let s = SpeakerNaming.suggestions(attendees: ["Anna Berg", "Bo Ek"], library: ["Cid", "Bo Ek"], myName: "Me", typed: [])
    #expect(s == ["Anna Berg", "Bo Ek", "Cid"])
}

@Test func suggestionsSkipMyNameTypedNamesAndBadNames() {
    let s = SpeakerNaming.suggestions(attendees: ["Me", "Anna Berg", "Bo: Ek", " "], library: ["Cid"], myName: "Me",
                                      typed: ["anna berg"])
    #expect(s == ["Cid"])
}

@Test func attendeeNamesWrittenLastFirstAreTurnedAround() {
    #expect(SpeakerNaming.displayName("Berg, Anna") == "Anna Berg")
    #expect(SpeakerNaming.displayName("Anna Berg") == "Anna Berg")
    #expect(SpeakerNaming.displayName("  Anna  ") == "Anna")
}
