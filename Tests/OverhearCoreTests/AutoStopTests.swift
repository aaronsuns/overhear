import Foundation
import Testing
@testable import OverhearCore

@Test func autoStopQuietAfterLimit() {
    #expect(AutoStop.reason(elapsed: 3_600, sinceSpeech: 14 * 60, quietMinutes: 15, maxMinutes: 240) == nil)
    #expect(AutoStop.reason(elapsed: 3_600, sinceSpeech: 15 * 60, quietMinutes: 15, maxMinutes: 240)
            == "no speech for 15 min")
}

@Test func autoStopAtMaxLength() {
    #expect(AutoStop.reason(elapsed: 239 * 60, sinceSpeech: 0, quietMinutes: 15, maxMinutes: 240) == nil)
    #expect(AutoStop.reason(elapsed: 240 * 60, sinceSpeech: 0, quietMinutes: 15, maxMinutes: 240)
            == "reached the 4 h limit")
    #expect(AutoStop.reason(elapsed: 90 * 60, sinceSpeech: 0, quietMinutes: 15, maxMinutes: 90)
            == "reached the 1 h 30 min limit")
}

@Test func autoStopZeroTurnsARuleOff() {
    #expect(AutoStop.reason(elapsed: 99_999, sinceSpeech: 99_999, quietMinutes: 0, maxMinutes: 0) == nil)
}

@Test func autoStopSettingsDefaultsAndOldFiles() throws {
    #expect(Settings.default.stopAfterQuietMinutes == 15)
    #expect(Settings.default.maxRecordingMinutes == 240)
    let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"myName":"A"}"#.utf8))
    #expect(old.stopAfterQuietMinutes == 15 && old.maxRecordingMinutes == 240)
}

@Test func frontMatterNamesAutomaticStop() {
    var i = MeetingInfo(title: "t", start: Date(timeIntervalSince1970: 0), end: nil, app: "a", languages: [],
                        attendees: [], speakers: [], model: "m", version: "v", status: .final)
    #expect(!MeetingFile.frontMatter(i).contains("stopped:"))
    i.stoppedBy = "no speech for 15 min"
    #expect(MeetingFile.frontMatter(i).contains("stopped: \"no speech for 15 min\"\n"))
}
