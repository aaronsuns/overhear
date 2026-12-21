import Foundation
import Testing
@testable import OverhearCore

private func result(_ speakers: [String]) -> FinalResult {
    FinalResult(lines: speakers.enumerated().map { TranscriptLine(start: Double($0.offset), speaker: $0.element, text: "hi") },
                speakers: speakers,
                voices: Dictionary(uniqueKeysWithValues: speakers.filter { $0 != "Me" }.map { ($0, [Float(1)]) }))
}

@Test func aFirstNameBecomesTheOnlyAttendeeWithIt() {
    let (r, renames) = MeetingNames.complete(result(["Me", "Anna", "Speaker 1"]),
                                             attendees: ["Anna Berg", "Bo Ek"], myName: "Me")
    #expect(renames == ["Anna": "Anna Berg"])
    #expect(r.speakers == ["Me", "Anna Berg", "Speaker 1"])
    #expect(r.lines.map(\.speaker) == ["Me", "Anna Berg", "Speaker 1"])
    #expect(Set(r.voices.keys) == ["Anna Berg", "Speaker 1"])
}

@Test func firstNamesMatchIgnoringCaseAndAccents() {
    let (_, renames) = MeetingNames.complete(result(["Me", "andre"]), attendees: ["André Lind"], myName: "Me")
    #expect(renames == ["andre": "André Lind"])
}

@Test func twoAttendeesWithTheFirstNameLeaveItAlone() {
    let (r, renames) = MeetingNames.complete(result(["Me", "Anna"]), attendees: ["Anna Berg", "Anna Ek"], myName: "Me")
    #expect(renames.isEmpty)
    #expect(r.speakers == ["Me", "Anna"])
}

@Test func placeholdersFullNamesAndMyNameAreLeftAlone() {
    let (_, renames) = MeetingNames.complete(result(["Me", "Speaker 1", "Bo Ek", "Cid"]),
                                             attendees: ["Speaker Two", "Bo Ek", "Me Myself"], myName: "Me")
    #expect(renames.isEmpty)
}

@Test func aFullNameAlreadyUsedByAnotherVoiceIsNotGivenTwice() {
    let (_, renames) = MeetingNames.complete(result(["Me", "Anna", "Anna Berg"]), attendees: ["Anna Berg"], myName: "Me")
    #expect(renames.isEmpty)
}
